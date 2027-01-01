using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Media;
using Openfy.Core;

namespace Openfy.Windows.Views;

public sealed partial class MainWindow
{
    internal async Task<object> CheckFriendsAsync()
    {
        if (socialEntry == null || !socialEntry.IsLoaded) throw new IOException("Falta el acceso a Amigos.");
        if (profileButton?.IsLoaded != true || sidebarIdentity != null)
            throw new IOException("Falta el acceso local al perfil.");
        new ButtonAutomationPeer(profileButton).Invoke();
        async Task WaitFor(string expression, string failure)
        {
            for (int attempt = 0; attempt < 140; attempt++) {
                if (socialReady && socialCore != null && await socialCore.ExecuteScriptAsync("!!(" + expression + ")") == "true") return;
                await Task.Delay(125);
            }
            throw new IOException(failure + " " + socialPhase);
        }
        await WaitFor("document.querySelector('.of-native .of-title') && crypto.subtle && indexedDB", "No se abrió el panel local.");
        if (profileButton.ActualWidth <= 0 || socialLayer?.Parent != socialHost || Grid.GetColumn(socialHost) != 1 ||
            Grid.GetRow(socialLayer) != 2 || socialLayer.ActualWidth > Math.Min(SocialContract.DrawerWidth, socialHost.ActualWidth) + 1 ||
            socialLayer.HorizontalAlignment != HorizontalAlignment.Right || SocialPageOpen ||
            pageScroll.Visibility != Visibility.Visible && searchSurface.Visibility != Visibility.Visible)
            throw new IOException("Amigos cubre la barra lateral.");
        await WaitFor("document.querySelector('.of-drawer') && !document.querySelector('[aria-label=\"Tu música\"]')", "El panel derecho conserva el acceso antiguo.");
        if (socialCore!.Source != SocialContract.Page) throw new IOException("Origen inesperado.");
        await socialCore.ExecuteScriptAsync("crypto.subtle.generateKey({name:'AES-GCM',length:256},false,['encrypt','decrypt']).then(k=>window.keyReady=!k.extractable)");
        await WaitFor("window.keyReady && document.documentElement.scrollWidth <= innerWidth + 1", "No se validó el almacenamiento o el tamaño del panel.");
        var args = Environment.GetCommandLineArgs();
        var pos = Array.IndexOf(args, "--social-test-port");
        var account = false;
        var reader = false;
        if (pos >= 0 && pos + 1 < args.Length && int.TryParse(args[pos + 1], out int port) && port is >= 1024 and <= 65535) {
            await WaitFor("document.querySelector('.of-welcome .of-white')", "Falta el botón de conexión.");
            await socialCore.ExecuteScriptAsync("""
                window.fill = (selector,value) => { const field=document.querySelector(selector); field.value=value;field.dispatchEvent(new Event('input',{bubbles:true})) };
                window.button = label => [...document.querySelectorAll('button')].find(node=>node.textContent.trim()===label);
                """ + $"localStorage.setItem('openfy-social-origin','http://127.0.0.1:{port}');button('Iniciar sesión').click()");
            await WaitFor("button('Crear cuenta de Openfy') && document.body.innerText.includes('Entorno local de pruebas')", "El servidor no es de ensayo.");
            await WaitFor("!document.querySelector('input[type=url]') && !document.body.innerText.includes('127.0.0.1')", "Se mostró una dirección técnica.");
            await socialCore.ExecuteScriptAsync("button('Crear cuenta de Openfy').click()");
            await WaitFor("document.querySelector('.of-login input[autocomplete=username]')", "No se abrió el registro.");
            await socialCore.ExecuteScriptAsync("""
                const testUser='win_'+Math.random().toString(36).slice(2,10);
                fill('input[type=email]',testUser+'@example.test');
                fill('input[type=password]','Solo-para-pruebas');
                fill('input[autocomplete=username]',testUser);
                document.querySelector('.of-login input[type=checkbox]').click();
                """);
            await socialCore.ExecuteScriptAsync("button('Crear perfil').click()");
            await WaitFor("button('Editar perfil') && !document.querySelector('[role=alert]')", "No se registró el perfil de ensayo.");
            await socialCore.ExecuteScriptAsync("button('Compartir perfil').click()");
            await WaitFor("document.querySelector('.of-dialog input')?.value.startsWith('openfy-profile:v1:') && !document.querySelector('.of-progress')", "No se generó el enlace del perfil.");
            await socialCore.ExecuteScriptAsync("document.querySelector('.of-dialog [aria-label=Cerrar]').click()");
            await WaitFor("!document.querySelector('.of-dialog') && !document.querySelector('.of-progress')", "Compartir dejó ocupado el panel.");
            await socialCore.ExecuteScriptAsync("button('Editar perfil').click()");
            await WaitFor("document.querySelector('.of-edit-banner') && !button('Elegir banner')", "Se repitieron los controles de imagen.");
            await socialCore.ExecuteScriptAsync("document.querySelector('.of-edit-banner').click()");
            await WaitFor("button('Elegir banner') && button('Ver banner').disabled && button('Quitar banner').disabled", "No se abrió el menú de banner.");
            await socialCore.ExecuteScriptAsync("document.querySelector('.of-dialog [aria-label=Cerrar]').click()");
            await WaitFor("!document.querySelector('.of-dialog') && button('Volver')", "No se cerró el menú de banner.");
            await socialCore.ExecuteScriptAsync("button('Volver').click()");
            await WaitFor("button('Privacidad')", "No se volvió al perfil.");
            // Keep the local UI check independent of the user's camera and the surrounding BLE devices.
            await socialCore.ExecuteScriptAsync("button('Privacidad').click()");
            await WaitFor("button('Guardar privacidad')", "No se abrió Privacidad.");
            await socialCore.ExecuteScriptAsync("""
                const toggle = [...document.querySelectorAll('label')].find(l=>l.textContent.includes('Conectar cerca')).querySelector('input');
                if (toggle.checked) toggle.click();
                button('Guardar privacidad').click();
                """);
            await WaitFor("button('Editar perfil') && !document.querySelector('[role=alert]')", "No se guardó la privacidad.");
            await socialCore.ExecuteScriptAsync("""
                Object.defineProperty(navigator, 'mediaDevices', {configurable:true, value:{
                    getUserMedia:()=>Promise.reject(new DOMException('Permission denied','NotAllowedError'))
                }});
                document.querySelector('[aria-label="Conectar cerca"]').click();
                """);
            await WaitFor("button('Mostrar mi QR') && !document.querySelector('.of-radar')", "No se respetó la detección desactivada.");
            await socialCore.ExecuteScriptAsync("button('Mostrar mi QR').click()");
            await WaitFor("document.querySelector('.of-qr img')?.naturalWidth > 0", "No se creó el QR.");
            await socialCore.ExecuteScriptAsync("""
                const qr=document.querySelector('.of-qr img');
                window.invitation=document.querySelector('.of-qr code').textContent.trim();
                const canvas=document.createElement('canvas'); canvas.width=qr.naturalWidth;canvas.height=qr.naturalHeight;
                canvas.getContext('2d').drawImage(qr,0,0);
                canvas.toBlob(blob=>window.imageFile=new File([blob],'qa.png',{type:'image/png'}));
                button('Escanear QR').click();
                """);
            await WaitFor("window.imageFile && button('Abrir cámara')", "No se pudo elegir una imagen sin acceso a la cámara.");
            await socialCore.ExecuteScriptAsync("""
                const input=document.querySelector('.of-camera input[type=file]'), dt=new DataTransfer();
                dt.items.add(window.imageFile); input.files=dt.files; input.dispatchEvent(new Event('change',{bubbles:true}));
                """);
            await WaitFor("button('Guardar invitación') && [...document.querySelectorAll('input')].some(i=>i.value===window.invitation)",
                "El lector no reconoció la imagen o permitió usar una invitación propia.");
            reader = true;
            await socialCore.ExecuteScriptAsync("document.querySelector('.of-title').click()");
            await WaitFor("button('Sesión privada')", "Falta la sesión privada.");
            if (args.Contains("--social-capture")) {
                await Task.Delay(450);
                await SaveWindowFrameAsync(Path.Combine(ViewModels.MainViewModel.StateDirectory(), "friends-drawer.png"));
            }
            await socialCore.ExecuteScriptAsync("button('Sesión privada').click()");
            await WaitFor("document.body.innerText.includes('Tu actividad está oculta')", "No se confirmó la sesión privada.");
            account = model.SocialSigned && File.Exists(ViewModels.MainViewModel.SocialFlag);
            if (!account) throw new IOException("No se activó la protección de actividad.");
        }
        await socialCore.ExecuteScriptAsync("document.querySelector('[aria-label=\"Cerrar Amigos\"]').click()");
        await WaitFor("!document.querySelector('.of-social')", "El panel siguió abierto.");
        if (socialOpen) throw new IOException("El panel no se cerró.");
        OpenFriends();
        await WaitFor("window.keyReady && document.querySelector('.of-native .of-title')", "No se conservó la sesión local.");
        if (account) await WaitFor("document.body.innerText.includes('Tu actividad está oculta')", "La sesión privada terminó al ocultar el panel.");
        CloseFriends();
        if (account) {
            await WaitFor("!document.querySelector('.of-social')", "No se cerró Amigos.");
            if (sidebarIdentity == null || !AutomationProperties.GetName(profileButton).Contains("@" + sidebarIdentity.Handle))
                throw new IOException("Falta la identidad en la barra lateral.");
            static Button? FindAction(DependencyObject parent, string id) {
                if (parent is Button b && AutomationProperties.GetAutomationId(b) == id) return b;
                for (int i = 0; i < VisualTreeHelper.GetChildrenCount(parent); i++)
                    if (FindAction(VisualTreeHelper.GetChild(parent, i), id) is { } found) return found;
                return null;
            }
            foreach (var (target, expected) in new[] {
                ("mine", "button('Editar perfil')"), ("edit", "document.querySelector('.of-edit-banner')"),
                ("privacy", "button('Guardar privacidad')"), ("account", "button('Cerrar sesión')")
            }) {
                if (target == "mine" && args.Contains("--social-capture")) {
                    await Task.Delay(500);
                    if (await SaveWindowFrameAsync(Path.Combine(ViewModels.MainViewModel.StateDirectory(), "profile-shortcut.png")) == null)
                        throw new IOException("No se pudo capturar el acceso al perfil.");
                }
                new ButtonAutomationPeer(profileButton).Invoke();
                await Task.Delay(450);
                if (profileCard?.Content is not FrameworkElement { IsLoaded: true } card || socialOpen ||
                    FindAction(card, "profile." + target) is not { } action)
                    throw new IOException("No se encontró la acción del perfil: " + target);
                if (target == "mine" && args.Contains("--social-capture")) {
                    await Task.Delay(550);
                    if (await SaveWindowFrameAsync(Path.Combine(ViewModels.MainViewModel.StateDirectory(), "profile-card.png")) == null)
                        throw new IOException("No se pudo capturar la tarjeta de perfil.");
                }
                new ButtonAutomationPeer(action).Invoke();
                await WaitFor(expected, "Destino del perfil incorrecto: " + target);
                if (target == "mine") {
                    if (sidebarIdentity?.Anthem != null) {
                        await WaitFor("document.querySelector('.of-anthem')", "Falta la canción de perfil.");
                        if (model.Playing) throw new IOException("La canción se inició sin pulsar reproducir.");
                    }
                    if (args.Contains("--social-capture")) {
                        await Task.Delay(800);
                        if (profileTint == null || frameBackground.Color != ArtistThemes.Color(profileTint.Background))
                            throw new IOException("El marco no adoptó el color del perfil.");
                        if (Grid.GetRow(socialLayer) != 0 || Grid.GetRowSpan(socialLayer) != 3 || topbarBack.Visibility != Visibility.Visible)
                            throw new IOException("La cabecera no se superpone al banner.");
                        await SaveWindowFrameAsync(Path.Combine(ViewModels.MainViewModel.StateDirectory(), "profile.png"));
                        await socialCore.ExecuteScriptAsync("document.querySelector('.of-profile').style.minHeight='220vh';window.scrollTo(0,document.querySelector('.of-id h2').getBoundingClientRect().bottom-56)");
                        for (int i = 0; !profileScrolled && i < 35; i++) await Task.Delay(70);
                        if (!profileScrolled || topbarArtistName?.Text != sidebarIdentity?.Name ||
                            profileCanPlay != (sidebarIdentity?.Anthem != null) || model.Playing)
                            throw new IOException("No se mostró el nombre al desplazar el perfil.");
                        await Task.Delay(350);
                        await SaveWindowFrameAsync(Path.Combine(ViewModels.MainViewModel.StateDirectory(), "profile-compact.png"));
                        await socialCore.ExecuteScriptAsync("window.scrollTo(0,0);document.querySelector('.of-profile').style.removeProperty('min-height')");
                        await Task.Delay(300);
                        if (profileScrolled) throw new IOException("La barra no volvió al estado inicial.");
                        await socialCore.ExecuteScriptAsync("button('Compartir playlist').click()");
                        await WaitFor("document.querySelector('.of-profile .of-sheet-collection .of-tabs')", "Se perdió el perfil al compartir.");
                        await Task.Delay(350);
                        await SaveWindowFrameAsync(Path.Combine(ViewModels.MainViewModel.StateDirectory(), "share-playlist.png"));
                        await socialCore.ExecuteScriptAsync("document.querySelector('.of-sheet-collection .of-dialog-head button').click()");
                        await WaitFor("document.querySelector('.of-profile') && !document.querySelector('.of-dialog')", "No se volvió al perfil.");
                        if (await socialCore.ExecuteScriptAsync("!!document.querySelector('.of-profile-list .of-row')") == "true") {
                            await socialCore.ExecuteScriptAsync("document.querySelector('.of-profile-list .of-row').click()");
                            await WaitFor("document.querySelector('.of-track')", "No se abrió la colección.");
                            await Task.Delay(700);
                            await SaveWindowFrameAsync(Path.Combine(ViewModels.MainViewModel.StateDirectory(), "playlist.png"));
                        }
                    }
                    if (profileTint != null)
                    {
                        new ButtonAutomationPeer(topbarBack).Invoke();
                        await WaitFor("document.querySelector('.of-feed-head')", "Atrás no volvió a Amigos.");
                        if (profileTint != null) throw new IOException("Amigos conservó el color del perfil.");
                    }
                    new ButtonAutomationPeer(navButtons["home"]).Invoke();
                    await WaitFor("!document.querySelector('.of-social')", "Inicio no cerró Amigos.");
                    if (profileTint != null) throw new IOException("Inicio conservó el tinte del perfil.");
                    continue;
                }
                if (target == "edit" && sidebarIdentity?.Anthem != null && args.Contains("--social-capture")) {
                    await socialCore.ExecuteScriptAsync("document.querySelector('.of-anthem-picker .of-row').click()");
                    await WaitFor("document.querySelector('.of-sheet-song .of-row')", "No se abrió el selector.");
                    await socialCore.ExecuteScriptAsync("document.querySelector('.of-sheet-song .of-row').click()");
                    await WaitFor("document.querySelector('.of-timeline input')", "No se abrió la línea de tiempo.");
                    await socialCore.ExecuteScriptAsync("fill('.of-timeline input','42')");
                    await WaitFor("document.querySelector('.of-times').innerText.includes('0:42')", "El inicio no se actualizó.");
                    if (model.Playing || profileAudio != null) throw new IOException("El editor inició el audio por sí solo.");
                    await Task.Delay(300);
                    await SaveWindowFrameAsync(Path.Combine(ViewModels.MainViewModel.StateDirectory(), "clip.png"));
                    await socialCore.ExecuteScriptAsync("document.querySelector('.of-dialog-head button').click()");
                    await WaitFor("!document.querySelector('.of-sheet-song')", "No se cerró el selector.");
                }
                if (target == "account") {
                    await socialCore.ExecuteScriptAsync("button('Cerrar sesión').click()");
                    await WaitFor("document.querySelector('.of-dialog .of-signout')", "El panel no pidió confirmación para salir.");
                    if (args.Contains("--social-capture")) {
                        await Task.Delay(400);
                        await SaveWindowFrameAsync(Path.Combine(ViewModels.MainViewModel.StateDirectory(), "signout-panel.png"));
                    }
                    await socialCore.ExecuteScriptAsync("button('Cancelar').click()");
                    await WaitFor("!document.querySelector('.of-dialog') && button('Cerrar sesión')", "Cancelar no conservó la sesión.");
                    if (sidebarIdentity == null) throw new IOException("Cancelar cerró la sesión.");
                }
                CloseFriends();
                await WaitFor("!document.querySelector('.of-social')", "No se cerró el destino del perfil.");
                for (int i = 0; profileCard != null && i < 30; i++) await Task.Delay(50);
            }
            foreach (var choice in new[] { "CloseButton", "PrimaryButton" })
            {
                new ButtonAutomationPeer(profileButton).Invoke();
                await Task.Delay(450);
                if (profileCard?.Content is not FrameworkElement { IsLoaded: true } card || FindAction(card, "profile.signout") is not { } leave)
                    throw new IOException("Falta Cerrar sesión en la tarjeta.");
                new ButtonAutomationPeer(leave).Invoke();
                Button? answer = null;
                for (int i = 0; answer == null && i < 40; i++) {
                    await Task.Delay(50);
                    answer = DialogButton(choice);
                }
                if (answer == null) throw new IOException("No se pidió confirmación para cerrar sesión.");
                await Task.Delay(500);
                if (DialogButton("CloseButton")?.FocusState is null or FocusState.Unfocused)
                    throw new IOException("El foco inicial no está en Cancelar.");
                if (choice == "CloseButton" && args.Contains("--social-capture"))
                    await SaveWindowFrameAsync(Path.Combine(ViewModels.MainViewModel.StateDirectory(), "signout-dialog.png"));
                new ButtonAutomationPeer(answer).Invoke();
                for (int i = 0; confirmingSignOut && i < 40; i++) await Task.Delay(50);
                if (choice == "CloseButton") {
                    await Task.Delay(700);
                    if (sidebarIdentity == null || !model.SocialSigned) throw new IOException("Cancelar cerró la sesión.");
                    continue;
                }
                for (int i = 0; (sidebarIdentity != null || model.SocialSigned) && i < 100; i++) await Task.Delay(100);
                if (sidebarIdentity != null || profilePhoto != null || profileCover != null || model.SocialSigned)
                    throw new IOException("El acceso lateral conservó datos tras cerrar sesión.");
            }
            OpenFriends();
            await WaitFor("button('Iniciar sesión')", "No se volvió al acceso sin cuenta.");
            CloseFriends();
        }
        return new { passed = true, account, reopened = true, protectedStorage = true, reader, sidebar = account };
    }
}
