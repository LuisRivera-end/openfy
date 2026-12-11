using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;
using Openfy.Core;
using Openfy.Windows.ViewModels;

namespace Openfy.Windows.Views;

public sealed partial class PlayerWindow
{
    // Isolated opt-in QA, driven by --visual-players --big-picture-automix.
    internal async Task<object> VerifyBigPictureAutomixAsync(string directory)
    {
        void Require(bool condition, string message) { if (!condition) throw new InvalidOperationException(message); }
        void Trace(string step) => File.AppendAllText(Path.Combine(directory, "automix-trace.txt"), $"{DateTime.Now:HH:mm:ss.fff} {step}{Environment.NewLine}");
        async Task Until(Func<bool> condition, string message, int milliseconds = 10000) {
            long start = Environment.TickCount64;
            while (!condition() && Environment.TickCount64 - start < milliseconds) { model.Tick(); await Task.Delay(30); }
            Require(condition(), message);
        }
        var songs = model.Library.Tracks.Take(2).Select(track => model.Describe(new("local", track.Id))).ToArray();
        Require(Full && songs.Length == 2, "Se necesitan dos canciones para comprobar la mezcla de portadas.");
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
                if (mode == "crossfade") { model.SetSmartDuration(false); model.SetCrossfadeSeconds(6); }
                else model.SetSmartDuration(smartDuration); // Restore what the crossfade leg changed.
                await Prepare(mode, 14);
                lastStart = null;
                string incomingId = NextId(), incomingTitle = model.Queue[1].Title;
                Require(previewSong == null, $"La tarjeta sigue visible con {mode}.");
                await model.ToggleAsync();
                await Until(() => lastStart != null, $"{mode} no empezó a mezclar.", 16000);
                var start = lastStart!;
                if (!MixScene.Presents(start.DurationSec)) {
                    await Until(() => visualQueueId == incomingId, $"La mezcla corta de {mode} no cambió de escena.", 8000);
                    Require(mixScene == null, $"Una mezcla de {start.DurationSec:0.00} s mostró la escena de dos portadas.");
                    return new { mode, durationSec = start.DurationSec, scene = false };
                }
                Trace("step 3");
                // 3. Scene starts: the slot is empty under the pair and the info belongs to the incoming song.
                Require(mixScene?.Generation == start.Generation && artworkFrame.Opacity == 0, $"No empezó la escena de mezcla de {mode}.");
                await Until(() => title.Text == incomingTitle, "El título no pasó a la canción entrante al empezar la mezcla.", 800);
                Trace("step 4");
                // 4. Mixing phase: the pair rests inside the slot without overlapping, over the beams.
                double e = MixScene.PhaseSeconds(start.DurationSec);
                double Elapsed() => model.Engine.TryGetTransitionProgress(start.Generation, out double p) ? p * start.DurationSec : -1;
                await Until(() => Elapsed() > e + 0.1, "La mezcla no llegó a la fase de reposo.", 6000);
                Require(Elapsed() < start.DurationSec - e, "La fase de reposo terminó antes de comprobarla.");
                await Task.Delay(50);
                var slot = presentationArtBounds;
                Require(mixOut!.Visibility == Visibility.Visible && mixIn!.Visibility == Visibility.Visible, "Faltan las dos portadas de la mezcla.");
                // Covers keep the slot size and move through Translation/Scale, never through layout.
                double outLeft = mixOut.Translation.X, inLeft = mixIn.Translation.X;
                double outWidth = mixOut.Width * mixOut.Scale.X, inWidth = mixIn.Width * mixIn.Scale.X, stage = pictureRoot!.ActualWidth;
                var (expectedLeft, expectedRight) = MixScene.Pair(new(slot.X, slot.Y, slot.Width, slot.Height), stage);
                Require(outLeft >= -1 && inLeft + inWidth <= stage + 1 && outLeft + outWidth <= inLeft, $"El par no cabe en el escenario: {outLeft:0}/{inLeft:0} de {stage:0}.");
                Require(Math.Abs(outLeft - expectedLeft.X) < 1.5 && Math.Abs(inLeft - expectedRight.X) < 1.5 && Math.Abs(outWidth - expectedLeft.Width) < 1.5,
                    $"El par no se reparte por el escenario: {outLeft:0}/{inLeft:0}, {outWidth:0} px; esperado {expectedLeft.X:0}/{expectedRight.X:0}, {expectedLeft.Width:0} px.");
                Require(mixBeams?.Shown == true, "Los haces de luz no están encendidos durante la mezcla.");
                Require(mixInImage?.Source != null, "La portada entrante no estaba lista.");
                if (capture != null) await CaptureAsync(Path.Combine(directory, capture + "-pair.png"));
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
                return new { mode, durationSec = start.DurationSec, scene = true };
            }
            // The crossfade scene leg runs first: its incoming song has never been the current one yet, so the
            // cover size SyncPicture decodes at is still cold in Ui.Cover's cache. That is the exact condition
            // under which the landed cover used to stay invisible after FinishMix reused the mix bitmap.
            var crossfade = await RunMix("crossfade", "windows-crossfade");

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
            return new { noCardWhileMixing = true, liveModeSwitch = true, automix, crossfade, pauseCancels = new { milliseconds = pauseMs }, reducedMotion = true };
        } finally {
            model.MixStarting -= recordStart;
            model.Settings.Effects = true;
            model.SetTransitionMode("off");
            model.SetSmartDuration(smartDuration);
        }
    }
}
