using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Controls;
using Openfy.Windows.Services;
using Openfy.Core;
using Openfy.Windows.ViewModels;

namespace Openfy.Windows.Views;

public sealed partial class PlayerWindow
{
    // Isolated opt-in QA, driven by --visual-players --big-picture-automix.
    internal async Task<object> VerifyBigPictureAutomixAsync(string directory, MixScene.Arrangement arrangement)
    {
        void Require(bool condition, string message) { if (!condition) throw new InvalidOperationException(message); }
        void Trace(string step) => File.AppendAllText(Path.Combine(directory, "automix-trace.txt"), $"{DateTime.Now:HH:mm:ss.fff} {step}{Environment.NewLine}");
        async Task Until(Func<bool> condition, string message, int milliseconds = 10000) {
            long start = Environment.TickCount64;
            while (!condition() && Environment.TickCount64 - start < milliseconds) { model.Tick(); PumpMixIfStalled(); await Task.Delay(15); }
            Require(condition(), message);
        }
        // Waits while the scene keeps moving, even if the window is occluded (see PumpMixIfStalled).
        async Task Hold(int milliseconds) {
            long start = Environment.TickCount64;
            while (Environment.TickCount64 - start < milliseconds) { model.Tick(); PumpMixIfStalled(); await Task.Delay(15); }
        }
        var songs = model.Library.Tracks.Take(2).Select(track => model.Describe(new("local", track.Id))).ToArray();
        Require(Full && songs.Length == 2, "Se necesitan dos canciones para comprobar la mezcla de portadas.");
        string previousLayout = model.Settings.MixLayout;
        string layoutKey = MixScene.ArrangementKey(arrangement);
        model.Settings.MixLayout = layoutKey;
        model.Settings.Effects = true;
        bool smartDuration = model.Settings.AudioEffects.SmartDuration;
        MixStart? lastStart = null;
        Action<MixStart> recordStart = mix => lastStart = mix;
        model.MixStarting += recordStart;
        try {
            async Task Prepare(string mode, double seekFromEnd) {
                model.SetTransitionMode(mode);
                await model.PlayCollectionAsync(songs); model.Engine.Pause(); model.Tick(); ResetBigPicture(); PictureActivity();
                await Until(() => !model.LyricsPending, "La letra de la prueba no terminó de cargarse.");
                await model.SeekAsync(Math.Max(0, model.Duration - seekFromEnd)); model.Tick(); UpdatePicture();
            }
            string NextId() => model.Queue[1].Entry.QueueId;

            Trace("step 1");

            // 1. AutoMix: no card in the last seconds, only the silent prefetch of the next cover.
            await Prepare("automix", 7);
            Require(model.MixesTransitions, "AutoMix no cuenta como mezcla.");
            await Until(() => mixCover?.QueueId == NextId() && mixInImage?.Source != null, "No se precargó la portada siguiente con AutoMix.");
            Require(previewSong == null && nextCard?.Visibility == Visibility.Collapsed, "La tarjeta «A continuación» apareció con AutoMix.");

            Trace("step 2");

            // 2. Live mode switches: off shows the card, AutoMix sends it out to the right, off brings it back.
            model.SetTransitionMode("off"); model.Tick();
            await Until(() => previewSong != null && nextCard?.Visibility == Visibility.Visible && !cardMoving, "La tarjeta no apareció al desactivar las transiciones.");
            bool leftRight = false;
            void SampleLeave(object? sender, object args) { if (cardLeaving && previewBounds.X > CardTarget().X + 1) leftRight = true; }
            CompositionTarget.Rendering += SampleLeave;
            try {
                model.SetTransitionMode("automix"); model.Tick();
                await Until(() => previewSong == null && nextCard?.Visibility == Visibility.Collapsed && !cardMoving, "La tarjeta no se retiró al activar AutoMix.", 2000);
            } finally { CompositionTarget.Rendering -= SampleLeave; }
            Require(leftRight, "La tarjeta no salió por la derecha al activar AutoMix.");
            model.SetTransitionMode("off"); model.Tick();
            await Until(() => previewSong != null && nextCard?.Visibility == Visibility.Visible, "La tarjeta no reapareció al volver a «Desactivado».");

            async Task<object> RunMix(string mode, string? capture) {
                // A fixed 6 s crossfade: smart duration shortens it on the quiet synthetic fixtures.
                if (mode == "crossfade") { model.SetSmartDuration(false); model.SetCrossfadeSeconds(10); }
                else model.SetSmartDuration(smartDuration); // Restore what the crossfade leg changed.
                await Prepare(mode, 14);
                lastStart = null;
                string incomingId = NextId(), incomingTitle = model.Queue[1].Title;
                Require(previewSong == null, $"La tarjeta sigue visible con {mode}.");
                // Baseline frame pacing of Big Picture while the outgoing song plays, before the scene exists.
                var baseline = new List<double>();
                double lastBaseline = -1;
                void SampleBaseline(object? sender, object args) {
                    if (args is not RenderingEventArgs r) return;
                    double now = r.RenderingTime.TotalSeconds;
                    if (lastBaseline >= 0 && lastStart == null) baseline.Add(now - lastBaseline);
                    lastBaseline = now;
                }
                CompositionTarget.Rendering += SampleBaseline;
                try {
                    await model.ToggleAsync();
                    await Until(() => lastStart != null, $"{mode} no empezó a mezclar.", 16000);
                } finally { CompositionTarget.Rendering -= SampleBaseline; }
                var start = lastStart!;
                if (!MixScene.Presents(start.DurationSec)) {
                    await Until(() => visualQueueId == incomingId, $"La mezcla corta de {mode} no cambió de escena.", 8000);
                    Require(mixScene == null, $"Una mezcla de {start.DurationSec:0.00} s mostró la escena de dos portadas.");
                    return new { mode, durationSec = start.DurationSec, scene = false };
                }
                Trace("step 3");
                // 3. Scene starts: the slot is empty under the pair and the info belongs to the incoming song.
                Require(mixScene?.Generation == start.Generation && (mixMotionFading || artworkFrame.Opacity == 0), $"No empezó la escena de mezcla de {mode}.");
                await Until(() => !mixMotionFading && artworkFrame.Opacity == 0 && title.Text == incomingTitle, "El título no pasó a la canción entrante al empezar la mezcla.", 800);
                Trace("step 4");
                // 4. Mixing phase: a centred pair, each cover about its resting place (depth and bass pulse scale it
                // about its own centre), with captions and the crossfader, over the beams.
                double e = MixScene.PhaseSeconds(start.DurationSec);
                double Elapsed() => model.Engine.TryGetTransitionProgress(start.Generation, out double p) ? p * start.DurationSec : start.DurationSec;
                // The visual clock trails the mixer on purpose (bounded catch-up, see MixScene.StepClock): wait for it.
                await Until(() => mixClock > e + 0.1, "La mezcla no llegó a la fase de reposo.", 6000);
                Require(mixClock < start.DurationSec - e, "La fase de reposo terminó antes de comprobarla.");
                await Hold(60);
                MixScene.Layout ExpectedLayout() => MixScene.Arrange(arrangement, portrait: false,
                    new(presentationStageBounds.X, presentationStageBounds.Y, presentationStageBounds.Width, presentationStageBounds.Height), pictureRoot!.ActualWidth);
                void CheckPair(string state) {
                    Require(mixOut!.Visibility == Visibility.Visible && mixIn!.Visibility == Visibility.Visible, "Faltan las dos portadas de la mezcla.");
                    var expected = ExpectedLayout();
                    var (left, right, bridge) = expected;
                    Require(mixArrangement == arrangement, $"Diseño de mezcla incorrecto ({state}).");
                    Require(Math.Abs(mixOut!.Translation.Y + mixOut.Height * mixOut.Scale.Y / 2 - left.Y - left.Height / 2) < 2 &&
                        Math.Abs(mixIn!.Translation.Y + mixIn.Height * mixIn.Scale.Y / 2 - right.Y - right.Height / 2) < 2,
                        $"Altura incorrecta de las portadas ({state}).");
                    Require((mixOutRole!.Visibility == Visibility.Visible) == expected.ShowRoles &&
                        (mixInRole!.Visibility == Visibility.Visible) == expected.ShowRoles, $"Roles incorrectos ({state}).");
                    var frame = Frame(mixClock, start.DurationSec);
                    Require((Canvas.GetZIndex(mixIn) > Canvas.GetZIndex(mixOut)) ==
                        MixScene.IncomingInFront(arrangement, frame.OutgoingGain, frame.IncomingGain), $"Orden de portadas incorrecto ({state}).");
                    // Covers keep the slot size and move through Translation/Scale, never through layout.
                    double outWidth = mixOut!.Width * mixOut.Scale.X, inWidth = mixIn!.Width * mixIn.Scale.X;
                    double outCentre = mixOut.Translation.X + outWidth / 2, inCentre = mixIn.Translation.X + inWidth / 2;
                    Require(Math.Abs(outCentre - (left.X + left.Width / 2)) < 2 && Math.Abs(inCentre - (right.X + right.Width / 2)) < 2,
                        $"El par no está centrado ({state}): {outCentre:0}/{inCentre:0}; esperado {left.X + left.Width / 2:0}/{right.X + right.Width / 2:0} (fotogramas {mixFrameCount}, reloj {mixClock:0.00} s, motor {Elapsed():0.00} s).");
                    double low = left.Width * (1 - MixScene.DepthScale) - 1, high = left.Width * (1 + MixScene.PulseScale) + 1;
                    Require(outWidth >= low && outWidth <= high && inWidth >= low && inWidth <= high, $"Tamaño de portada fuera de rango ({state}): {outWidth:0}/{inWidth:0} de {left.Width:0}.");
                    Require(mixInCaption!.Visibility == Visibility.Visible && mixInTitle!.Text == incomingTitle && mixOutTitle!.Text.Length > 0, $"Faltan los títulos de cada portada ({state}).");
                    Require(mixBridge!.Visibility == Visibility.Visible && mixBridge.Opacity > .9 && mixLabel!.Text == I18n.T(mode == "automix" ? "player.mix.labelAutomix" : "player.mix.labelCrossfade"), $"Falta el crossfader ({state}).");
                    // Same 2 px slack as the covers: the stage glides, and Diagonal scales the bridge with the side.
                    Require(Math.Abs(mixBridge.Translation.X + mixBridge.Width / 2 - bridge.X - bridge.Width / 2) < 2 &&
                        mixBridge.Width <= bridge.Width + 2 && Math.Abs(mixBridge.Translation.Y - bridge.Y) < 2 &&
                        Math.Abs(mixBridge.Height - bridge.Height) < 2,
                        $"El crossfader queda fuera de su espacio ({state}): x {mixBridge.Translation.X:0.0}/{bridge.X:0.0}, y {mixBridge.Translation.Y:0.0}/{bridge.Y:0.0}, {mixBridge.Width:0.0}×{mixBridge.Height:0.0} de {bridge.Width:0.0}×{bridge.Height:0.0}.");
                }
                CheckPair("controles");
                Require(mixBeams?.Shown == true, "Los haces de luz no están encendidos durante la mezcla.");
                Require(mixInImage?.Source != null, "La portada entrante no estaba lista.");
                // Entry pacing: every frame so far, before any capture blocks the UI thread.
                var entry = MixFramePacing();
                if (capture != null) await CaptureAsync(Path.Combine(directory, capture + "-" + layoutKey + ".png"));
                double sideFull = ExpectedLayout().Left.Width;
                object? compact = null;
                // 4b. Compact (idle) mode mid-mix: the stage grows to the bottom edge and the pair glides to it.
                if (Elapsed() < start.DurationSec - e - 0.8) {
                    SetPictureIdle(true);
                    await Hold(Immersive.CompactMilliseconds + 120);
                    if (mixScene != null && Elapsed() < start.DurationSec - e) {
                        CheckPair("compacto");
                        double sideCompact = ExpectedLayout().Left.Width;
                        Require(sideCompact >= sideFull - 0.5, $"El par compacto ({sideCompact:0} px) es menor que con controles ({sideFull:0} px).");
                        if (capture != null) await CaptureAsync(Path.Combine(directory, capture + "-compact.png"));
                        compact = new { sideFull = Math.Round(sideFull), sideCompact = Math.Round(sideCompact), slot = Math.Round(presentationArtBounds.Width) };
                    }
                }
                Trace("step 5");
                // 5. End: the incoming cover owns the slot again, audio continues, no mix cover is left behind.
                Trace("waiting end " + mode);
                await Until(() => mixScene == null, "La escena de mezcla no terminó.", (int)(start.DurationSec * 1000) + 4000);
                Require(visualQueueId == incomingId && model.Current?.Entry.QueueId == incomingId, "La escena final no es la canción entrante.");
                Require(artworkFrame.Opacity == 1 && mixOut.Visibility == Visibility.Collapsed && model.Playing, "La portada no volvió completa o se detuvo el audio.");
                await Until(() => mixIn.Visibility == Visibility.Collapsed, "La portada entrante de la mezcla quedó visible.", 1000);
                if (capture != null) await CaptureAsync(Path.Combine(directory, capture + "-done.png"));
                // The landed cover must be actually visible, not just inside an opaque frame: SyncPicture's
                // Ui.Cover parks the image visual at opacity 0 while its bitmap decodes, and FinishMix then
                // reuses the mix bitmap directly, which may never raise ImageOpened on artwork again.
                double ArtworkOpacity() => MotionUi.GetAttachment(artwork)?.Visual?.Opacity ?? (float)artwork.Opacity;
                Trace($"artwork landed: opacity={ArtworkOpacity():0.00}, source={(artwork.Source != null)}");
                await Until(() => ArtworkOpacity() > .99, "La imagen de la portada no recuperó la opacidad tras la mezcla.", 1500);
                Require(artwork.Source != null, "La portada restaurada no tiene imagen asignada.");
                var pacing = MixFramePacing();
                object Pace(IEnumerable<double> seconds) {
                    var sorted = seconds.Order().ToArray();
                    return sorted.Length == 0 ? new { count = 0 } : new { count = sorted.Length, medianMs = Math.Round(sorted[sorted.Length / 2] * 1000, 2),
                        p95Ms = Math.Round(sorted[(int)Math.Min(sorted.Length - 1, Math.Ceiling(sorted.Length * 0.95) - 1)] * 1000, 2), maxMs = Math.Round(sorted[^1] * 1000, 2) };
                }
                return new { mode, durationSec = start.DurationSec, scene = true, compact, occludedPacing = mixPumped,
                    framesBeforeMix = Pace(baseline),
                    framesEntry = new { count = entry.Frames, medianMs = Math.Round(entry.MedianMs, 2), p95Ms = Math.Round(entry.P95Ms, 2), maxMs = Math.Round(entry.MaxMs, 2) },
                    framesWithCaptures = new { count = pacing.Frames, medianMs = Math.Round(pacing.MedianMs, 2), p95Ms = Math.Round(pacing.P95Ms, 2), maxMs = Math.Round(pacing.MaxMs, 2) } };
            }
            // The crossfade scene leg runs first: its incoming song has never been the current one yet, so the
            // cover size SyncPicture decodes at is still cold in Ui.Cover's cache. That is the exact condition
            // under which the landed cover used to stay invisible after FinishMix reused the mix bitmap.
            var crossfade = await RunMix("crossfade", "windows-crossfade");

            if (arrangement == MixScene.Arrangement.Diagonal) {
                model.SetSmartDuration(false); model.SetCrossfadeSeconds(6);
                await Prepare("crossfade", 14);
                lastStart = null;
                await model.ToggleAsync();
                await Until(() => lastStart != null, "La mezcla diagonal no empezó.", 16000);
                var diagStart = lastStart!;
                await Until(() => mixClock > diagStart.DurationSec / 2, "La mezcla no llegó al relevo de portadas.");
                Require(Canvas.GetZIndex(mixIn!) > Canvas.GetZIndex(mixOut!), "La portada entrante no pasó al frente.");
                await CaptureAsync(Path.Combine(directory, "windows-crossfade-diagonal-in.png"));
                await Until(() => mixScene == null, "La escena diagonal no terminó.", (int)(diagStart.DurationSec * 1000) + 4000);
            }

            Trace("step 6");

            // 6. Pausing in the middle of the mix ends the scene within 600 ms and leaves it coherent.
            model.SetSmartDuration(false); model.SetCrossfadeSeconds(6);
            await Prepare("crossfade", 14);
            string pausedId = NextId();
            await model.ToggleAsync();
            await Until(() => mixScene != null && mixSeen, "La mezcla para pausar no empezó.", 16000);
            await Task.Delay(1500);
            long paused = Environment.TickCount64;
            Trace("pausing");
            await model.ToggleAsync();
            Trace("paused");
            await Until(() => mixScene == null, "La pausa no terminó la escena de mezcla.", 600);
            long pauseMs = Environment.TickCount64 - paused;
            Require(mixOut!.Visibility == Visibility.Collapsed && mixIn!.Visibility == Visibility.Collapsed, "La pausa dejó portadas de la mezcla visibles.");
            await Until(() => !sceneSwitching && visualQueueId == pausedId && artworkFrame.Opacity > .99, "La escena tras la pausa no quedó en la canción entrante.", 1500);


            Trace("step 7");

            // 7. AutoMix, summarised (short mix on the synthetic fixtures, so usually no two-cover scene).
            var automix = await RunMix("automix", "windows-automix");
            Trace("step 8");

            // 8. Effects off: neither card nor scene, the change is direct.
            model.Settings.Effects = false;
            await Prepare("automix", 7);
            Require(previewSong == null && nextCard?.Visibility == Visibility.Collapsed, "La tarjeta apareció con AutoMix y efectos desactivados.");
            await model.SeekAsync(Math.Max(0, model.Duration - 14)); model.Tick();
            string directId = NextId();
            bool sceneSeen = false;
            void SampleScene(object? sender, object args) { if (mixScene != null) sceneSeen = true; }
            CompositionTarget.Rendering += SampleScene;
            try {
                await model.ToggleAsync();
                await Until(() => visualQueueId == directId, "Con efectos desactivados no cambió la escena.", 20000);
            } finally { CompositionTarget.Rendering -= SampleScene; }
            Require(!sceneSeen && !promoting && flyingCover?.Visibility == Visibility.Collapsed, "Con efectos desactivados se animó la mezcla.");
            model.Engine.Pause(); model.Tick();
            return new { layout = layoutKey, noCardWhileMixing = true, liveModeSwitch = true, automix, crossfade, pauseCancels = new { milliseconds = pauseMs }, reducedMotion = true };
        } finally {
            model.MixStarting -= recordStart;
            model.Settings.MixLayout = previousLayout;
            model.Settings.Effects = true;
            model.SetTransitionMode("off");
            model.SetSmartDuration(smartDuration);
        }
    }
}
