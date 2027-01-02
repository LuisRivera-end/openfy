package app.openfy.android.ui

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.Settings
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.ErrorOutline
import androidx.compose.material.icons.filled.QrCodeScanner
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.LocalLifecycleOwner
import app.openfy.android.sync.PairingPayload
import app.openfy.android.sync.parsePairingPayload
import com.google.zxing.BinaryBitmap
import com.google.zxing.DecodeHintType
import com.google.zxing.NotFoundException
import com.google.zxing.PlanarYUVLuminanceSource
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.qrcode.QRCodeReader
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

@Composable
internal fun QrScannerOverlay(
    onScanned: (PairingPayload) -> Unit,
    onDismiss: () -> Unit,
    onInvitation: ((String) -> Unit)? = null,
) {
    val context = LocalContext.current
    val strings = LocalStrings.current
    val colors = OpenfyTheme.colors
    val material = OpenfyTheme.material
    val minimal = OpenfyTheme.isMinimal
    val clay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val typography = MaterialTheme.typography

    var hasCameraPermission by remember {
        mutableStateOf(
            ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) ==
                PackageManager.PERMISSION_GRANTED
        )
    }
    var permissionRequested by remember { mutableStateOf(false) }
    var invalidQr by remember { mutableStateOf(false) }

    val permissionLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.RequestPermission(),
    ) { granted ->
        hasCameraPermission = granted
        permissionRequested = true
    }

    LaunchedEffect(Unit) {
        if (!hasCameraPermission && !permissionRequested) {
            permissionLauncher.launch(Manifest.permission.CAMERA)
        }
    }

    BackHandler(onBack = onDismiss)

    Surface(
        modifier = Modifier.fillMaxSize(),
        color = colors.bg,
        tonalElevation = 0.dp,
        shadowElevation = 0.dp,
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .safeDrawingPadding(),
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = Gutter, vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                if (minimal) {
                    MinimalIconButton(Icons.AutoMirrored.Filled.ArrowBack, strings.t("common.back"), onClick = onDismiss, outlined = true)
                } else if (material) {
                    MaterialIconAction(Icons.AutoMirrored.Filled.ArrowBack, strings.t("common.back"), onDismiss)
                } else if (clay) {
                    TopBarClayAction(Icons.AutoMirrored.Filled.ArrowBack, strings.t("common.back"), onClick = onDismiss)
                } else {
                    ActionIcon(Icons.AutoMirrored.Filled.ArrowBack, strings.t("common.back"), action = onDismiss)
                }
                Text(
                    text = if (onInvitation != null) "Escanear invitación" else strings.t("lanSync.scanQr"),
                    style = typography.headlineMedium,
                    modifier = Modifier.weight(1f).semantics { heading() },
                )
            }

            if (!hasCameraPermission) {
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .padding(horizontal = Gutter),
                    contentAlignment = Alignment.Center,
                ) {
                    SettingsSectionCard(colors) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Icon(
                                imageVector = Icons.Default.QrCodeScanner,
                                contentDescription = null,
                                tint = colors.accent,
                                modifier = Modifier.size(28.dp),
                            )
                            Text(
                                text = if (onInvitation != null) "Permite el acceso a la cámara o vuelve y pega la invitación." else strings.t("lanSync.cameraDenied"),
                                style = typography.bodyMedium,
                                color = colors.text,
                            )
                        }
                        val retryClick: () -> Unit = { permissionLauncher.launch(Manifest.permission.CAMERA) }
                        if (minimal) {
                            MinimalPrimaryButton(
                                onClick = retryClick,
                                modifier = Modifier.fillMaxWidth(),
                            ) { Text(strings.t("lanSync.scanQr")) }
                        } else if (clay) {
                            ClayPrimaryButton(
                                onClick = retryClick,
                                modifier = Modifier.fillMaxWidth(),
                            ) { Text(strings.t("lanSync.scanQr")) }
                        } else {
                            Button(
                                onClick = retryClick,
                                modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp),
                            ) { Text(strings.t("lanSync.scanQr")) }
                        }
                        SettingsSecondaryButton(
                            onClick = {
                                val intent = Intent(
                                    Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                    Uri.fromParts("package", context.packageName, null),
                                )
                                runCatching { context.startActivity(intent) }
                            },
                        ) {
                            Text(strings.t("settings.title"))
                        }
                    }
                }
            } else {
                Column(
                    modifier = Modifier
                        .fillMaxSize()
                        .padding(horizontal = Gutter, vertical = 8.dp),
                    verticalArrangement = Arrangement.spacedBy(16.dp),
                ) {
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .weight(1f)
                            .clip(RoundedCornerShape(20.dp))
                            .background(Color.Black),
                        contentAlignment = Alignment.Center,
                    ) {
                        QrCameraPreview(
                            modifier = Modifier.fillMaxSize(),
                            onInvitation = onInvitation,
                            onPayloadScanned = { payload ->
                                invalidQr = false
                                onScanned(payload)
                            },
                            onInvalidQr = {
                                invalidQr = true
                            },
                        )
                        Box(
                            modifier = Modifier
                                .size(224.dp)
                                .border(
                                    BorderStroke(2.dp, Color.White.copy(alpha = 0.85f)),
                                    RoundedCornerShape(16.dp),
                                )
                                .clearAndSetSemantics { },
                        )
                    }

                    if (invalidQr) {
                        val containerColor = if (material) MaterialTheme.colorScheme.errorContainer else colors.raised
                        val contentColor = if (material) MaterialTheme.colorScheme.onErrorContainer else colors.text
                        Surface(
                            modifier = Modifier
                                .fillMaxWidth()
                                .semantics { liveRegion = LiveRegionMode.Polite },
                            color = containerColor,
                            shape = RoundedCornerShape(12.dp),
                            border = BorderStroke(1.dp, if (material) MaterialTheme.colorScheme.error else colors.accent),
                        ) {
                            Row(
                                modifier = Modifier.padding(12.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                Icon(
                                    imageVector = Icons.Default.ErrorOutline,
                                    contentDescription = null,
                                    tint = if (material) MaterialTheme.colorScheme.error else colors.accent,
                                )
                                Text(
                                    text = if (onInvitation != null) "Escanea una invitación de Amigos." else strings.t("lanSync.qrInvalid"),
                                    style = typography.bodyMedium,
                                    color = contentColor,
                                )
                            }
                        }
                    }

                    Text(
                        text = if (onInvitation != null) "Apunta al código de la otra persona en Conectar cerca." else strings.t("lanSync.scanHint"),
                        style = typography.bodyMedium,
                        color = colors.textMuted,
                        textAlign = TextAlign.Center,
                        modifier = Modifier.fillMaxWidth(),
                    )
                    Spacer(Modifier.height(4.dp))
                }
            }
        }
    }
}

@Composable
private fun QrCameraPreview(
    modifier: Modifier = Modifier,
    onInvitation: ((String) -> Unit)?,
    onPayloadScanned: (PairingPayload) -> Unit,
    onInvalidQr: () -> Unit,
) {
    val context = LocalContext.current
    val lifecycleOwner = LocalLifecycleOwner.current
    val mainExecutor = remember(context) { ContextCompat.getMainExecutor(context) }
    val previewView = remember(context) {
        PreviewView(context).apply {
            scaleType = PreviewView.ScaleType.FILL_CENTER
        }
    }
    val handled = remember { AtomicBoolean(false) }

    DisposableEffect(lifecycleOwner, previewView) {
        val analysisExecutor = Executors.newSingleThreadExecutor()
        val providerFuture = ProcessCameraProvider.getInstance(context)
        var boundProvider: ProcessCameraProvider? = null
        var disposed = false

        providerFuture.addListener(
            {
                if (disposed) return@addListener
                val provider = runCatching { providerFuture.get() }.getOrNull() ?: return@addListener
                boundProvider = provider

                val selector = when {
                    runCatching { provider.hasCamera(CameraSelector.DEFAULT_BACK_CAMERA) }.getOrDefault(false) ->
                        CameraSelector.DEFAULT_BACK_CAMERA
                    runCatching { provider.hasCamera(CameraSelector.DEFAULT_FRONT_CAMERA) }.getOrDefault(false) ->
                        CameraSelector.DEFAULT_FRONT_CAMERA
                    else -> return@addListener
                }

                val preview = Preview.Builder().build().apply {
                    surfaceProvider = previewView.surfaceProvider
                }
                val analysis = ImageAnalysis.Builder()
                    .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
                    .build()
                val analyzer = QrCodeAnalyzer(
                    onRawText = { text ->
                        if (handled.get()) return@QrCodeAnalyzer
                        if (onInvitation != null) {
                            if (SocialWire.invitation(text)) {
                                if (handled.compareAndSet(false, true)) mainExecutor.execute { onInvitation(text) }
                            } else mainExecutor.execute { onInvalidQr() }
                            return@QrCodeAnalyzer
                        }
                        val parsed = parsePairingPayload(text)
                        if (parsed != null) {
                            if (handled.compareAndSet(false, true)) {
                                mainExecutor.execute { onPayloadScanned(parsed) }
                            }
                        } else {
                            mainExecutor.execute { onInvalidQr() }
                        }
                    },
                )
                analysis.setAnalyzer(analysisExecutor, analyzer)

                runCatching {
                    provider.unbindAll()
                    provider.bindToLifecycle(lifecycleOwner, selector, preview, analysis)
                }
            },
            mainExecutor,
        )

        onDispose {
            disposed = true
            runCatching { boundProvider?.unbindAll() }
            analysisExecutor.shutdown()
        }
    }

    AndroidView(
        factory = { previewView },
        modifier = modifier,
    )
}

private class QrCodeAnalyzer(
    private val onRawText: (String) -> Unit,
) : ImageAnalysis.Analyzer {
    private val reader = QRCodeReader()
    private val hints = mapOf(
        DecodeHintType.TRY_HARDER to true,
        DecodeHintType.CHARACTER_SET to "UTF-8",
        DecodeHintType.ALSO_INVERTED to true,
    )
    private var lastInvalidAtMs = 0L

    override fun analyze(imageProxy: ImageProxy) {
        try {
            val plane = imageProxy.planes.firstOrNull() ?: return
            val width = imageProxy.width
            val height = imageProxy.height
            if (width <= 0 || height <= 0) return

            val yBytes = extractLuminance(plane.buffer, width, height, plane.rowStride)
            val source = PlanarYUVLuminanceSource(yBytes, width, height, 0, 0, width, height, false)
            val bitmap = BinaryBitmap(HybridBinarizer(source))
            val result = try {
                reader.decode(bitmap, hints)
            } catch (_: com.google.zxing.ReaderException) {
                // NotFound, Checksum and Format are ordinary "no QR in this frame" outcomes.
                null
            } finally {
                reader.reset()
            }

            val text = result?.text ?: return
            val parsed = parsePairingPayload(text)
            if (parsed != null || SocialWire.invitation(text)) {
                onRawText(text)
            } else {
                val now = System.currentTimeMillis()
                if (now - lastInvalidAtMs > 1_200L) {
                    lastInvalidAtMs = now
                    onRawText(text)
                }
            }
        } catch (_: Exception) {
            // Never let a malformed frame crash the analyzer thread.
        } finally {
            imageProxy.close()
        }
    }

    private fun extractLuminance(
        buffer: java.nio.ByteBuffer,
        width: Int,
        height: Int,
        rowStride: Int,
    ): ByteArray {
        val dup = buffer.duplicate().apply { rewind() }
        val out = ByteArray(width * height)
        if (rowStride == width && dup.remaining() >= out.size) {
            dup.get(out, 0, out.size)
            return out
        }
        val row = ByteArray(rowStride)
        for (y in 0 until height) {
            val remaining = dup.remaining()
            if (remaining <= 0) break
            val toRead = minOf(rowStride, remaining)
            dup.get(row, 0, toRead)
            System.arraycopy(row, 0, out, y * width, minOf(width, toRead))
        }
        return out
    }
}
