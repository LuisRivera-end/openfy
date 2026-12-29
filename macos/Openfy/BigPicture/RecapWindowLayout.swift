import SwiftUI
import WebKit

/// Keep the shared director, chapter list and export dialog intact. Only the
/// desktop presentation is installed in the local document, once it is ready.
@MainActor
enum RecapWindowLayout {
    static let handler = "openfyRecapWindow"
    static let world = WKContentWorld.world(name: "OpenfyRecapWindow")

    enum Destination: String { case save, share, cancel }

    static func install(in web: WKWebView, locale: Locale, radii: ThemeRadii) {
        let labels = [
            "share": AppearancePreferences.localized("Compartir", locale: locale),
            "save": AppearancePreferences.localized("Descargar (imagen, GIF o vídeo)", locale: locale),
            "previous": AppearancePreferences.localized("Tarjeta anterior", locale: locale),
            "next": AppearancePreferences.localized("Siguiente tarjeta", locale: locale),
            "keys": AppearancePreferences.localized("Atajos de teclado", locale: locale),
            "change": AppearancePreferences.localized("Cambiar tarjeta", locale: locale),
            "space": AppearancePreferences.localized("Espacio", locale: locale),
            "toggle": AppearancePreferences.localized("Pausar o reanudar", locale: locale),
            "close": AppearancePreferences.localized("Cerrar resumen", locale: locale),
            "position": AppearancePreferences.localized("Posición del vídeo", locale: locale),
            "expand": AppearancePreferences.localized("Ampliar tarjeta", locale: locale),
            "dismiss": AppearancePreferences.localized("Cerrar descargas", locale: locale)
        ]
        let arguments: [String: Any] = ["labels": labels, "css": css, "card": Double(radii.player),
                                        "control": Double(radii.control), "handler": handler]
        web.callAsyncJavaScript(script, arguments: arguments, in: nil, in: world, completionHandler: nil)
    }

    /// Returns once the first card can be seen. The page reports it before WebKit rasterizes the canvas,
    /// which can take over a second: reading a pixel back waits for that work.
    static func waitForPaint(in web: WKWebView) async {
        _ = try? await web.callAsyncJavaScript(paintScript, arguments: [:], in: nil, contentWorld: world)
    }

    private static let paintScript = """
    const canvas = document.querySelector('.screen canvas');
    const frame = () => new Promise(resolve => requestAnimationFrame(resolve));
    const drawn = async () => {
        await frame();
        canvas?.getContext('2d')?.getImageData(0, 0, 1, 1);
        await frame();
        await frame();
    };
    await Promise.race([drawn(), new Promise(resolve => setTimeout(resolve, 2500))]);
    """

    private static let script = """
    const root = document.querySelector('.recap-cinema-root');
    if (!root || root.querySelector('#macShare')) return;
    const find = selector => root.querySelector(selector);
    const make = (tag, text) => {
        const element = document.createElement(tag);
        element.textContent = text;
        return element;
    };
    const send = value => window.webkit.messageHandlers[handler].postMessage(value);
    const save = find('#openSave'), sheet = find('#saveSheet'), stage = find('main');
    if (!save || !sheet || !stage) return;
    const style = make('style', css);
    root.style.setProperty('--mac-card', card + 'px');
    root.style.setProperty('--mac-control', control + 'px');
    document.head.append(style);
    const share = make('button', labels.share);
    share.id = 'macShare';
    share.setAttribute('aria-haspopup', 'dialog');
    share.setAttribute('aria-controls', 'saveSheet');
    save.after(share);
    save.setAttribute('aria-label', labels.save);
    find('input').setAttribute('aria-label', labels.position);
    find('#dismiss').setAttribute('aria-label', labels.dismiss);
    find('#expand').setAttribute('aria-label', labels.expand);
    for (const [id, label, glyph] of [['prev', labels.previous, '‹'], ['next', labels.next, '›']]) {
        const button = make('button', label);
        const arrow = make('span', glyph);
        arrow.setAttribute('aria-hidden', 'true');
        button.prepend(arrow);
        button.className = 'mac-step mac-' + id;
        button.onclick = () => find('#' + id).click();
        find('#' + id).setAttribute('aria-label', label);
        stage.append(button);
    }
    const hints = make('section', '');
    hints.className = 'mac-keys';
    hints.append(make('strong', labels.keys));
    for (const [key, label] of [['← →', labels.change], [labels.space, labels.toggle], ['Esc', labels.close]]) {
        const row = make('p', label);
        row.prepend(make('kbd', key));
        hints.append(row);
    }
    stage.append(hints);
    const lifetime = new AbortController();
    const options = {signal: lifetime.signal};
    share.onclick = () => { send('share'); save.click(); };
    save.addEventListener('click', event => { if (event.isTrusted) send('save'); }, options);
    sheet.addEventListener('close', () => send('cancel'), options);
    window.addEventListener('pagehide', () => lifetime.abort(), {once: true});
    """

    private static let css = """
    #recap-root {
        --story-height: min(895px, 72.5dvh - 32px, 100dvh - 170px);
        --story-half: calc(var(--story-height) * 9 / 32);
        scrollbar-width: thin;
    }
    #recap-root header {height:54px;border:0}
    #recap-root .brand {font-size:19px}
    #recap-root #openSave, #recap-root #macShare {
        min-height:32px;padding:0 15px;font-size:13px;border-radius:var(--mac-control)
    }
    #recap-root #macShare {border:1px solid var(--dim)}
    #recap-root main {
        display:flex;flex-direction:column;align-items:center;position:relative;
        margin:0 auto;max-width:none;gap:0;--center:calc((100dvh - 54px - 92px) / 2);
        padding-top:calc(var(--center) - var(--story-height) / 2)
    }
    #recap-root .screen:not(.is-large) {
        width:calc(2 * var(--story-half));height:var(--story-height);
        border-radius:var(--mac-card);outline:1px solid var(--dim)
    }
    #recap-root main:has(.is-large) {padding-top:calc(var(--center) + var(--story-height) / 2)}
    #recap-root main:has(.is-large) .mac-step, #recap-root main:has(.is-large) .mac-keys {display:none}
    #recap-root .mac-step, #recap-root .mac-keys {
        position:absolute;top:var(--center);color:var(--mute);font-size:12px
    }
    #recap-root .mac-step {display:grid;gap:8px;transform:translateY(-50%)}
    #recap-root .mac-step span {
        display:grid;place-content:center;width:42px;height:42px;font-size:28px;
        border-radius:var(--mac-card);background:var(--dim);color:var(--paper)
    }
    #recap-root .mac-step:hover span {color:var(--acid)}
    #recap-root .mac-prev {right:calc(50% + var(--story-half) + 24px);justify-items:end}
    #recap-root .mac-next, #recap-root .mac-keys {left:calc(50% + var(--story-half) + 24px);text-align:left}
    #recap-root .mac-next {top:calc(var(--center) - 68px)}
    #recap-root .mac-keys {
        border:1px solid var(--dim);border-radius:var(--mac-control);padding:12px
    }
    #recap-root .mac-keys p {margin-top:8px}
    #recap-root kbd {padding:2px 5px;margin-right:6px;background:var(--dim);color:var(--paper)}
    #recap-root aside {
        width:min(560px,90vw);height:auto;display:grid;align-items:center;
        grid-template-columns:minmax(0,1fr) auto minmax(0,1fr);grid-template-rows:18px 24px 24px;
        margin-top:calc(var(--center) - var(--story-height) / 2 + 4px)
    }
    #recap-root .story-progress {grid-column:1/-1;grid-row:1}
    #recap-root #name, #recap-root #who {
        grid-column:1;font-size:13px;overflow:hidden;white-space:nowrap;text-overflow:ellipsis;
        margin:0;letter-spacing:normal;line-height:1.3
    }
    #recap-root #name {grid-row:2}
    #recap-root #who {grid-row:3;color:var(--mute)}
    #recap-root .control {grid-column:2;grid-row:2/4;margin:0;gap:4px}
    #recap-root .control button {height:32px;width:32px}
    #recap-root .control .mainButton {height:40px;width:40px}
    #recap-root .timeline {grid-column:3;grid-row:2/4;gap:6px;padding-left:12px;font-size:12px}
    #recap-root .timeline input {width:60px}
    #recap-root .kicker, #recap-root #why {display:none}
    #recap-root .trackTitle, #recap-root .list, #recap-root #fail {grid-column:1/-1}
    #recap-root .trackTitle {margin-top:24px}
    #recap-root .list {max-height:60dvh}
    @media (prefers-reduced-transparency: reduce) {
        #recap-root #saveSheet::backdrop {background:var(--dim);backdrop-filter:none}
    }
    """
}
