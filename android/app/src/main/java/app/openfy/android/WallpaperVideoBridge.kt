package app.openfy.android

import android.graphics.Bitmap
import android.graphics.ColorSpace
import android.graphics.PixelFormat
import android.graphics.SurfaceTexture
import android.hardware.HardwareBuffer
import android.media.Image
import android.media.ImageReader
import android.opengl.EGL14
import android.opengl.EGLConfig
import android.opengl.EGLContext
import android.opengl.EGLDisplay
import android.opengl.EGLSurface
import android.opengl.GLES11Ext
import android.opengl.GLES20
import android.os.Handler
import android.os.HandlerThread
import android.view.Surface
import app.openfy.android.ui.MotionVideo
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.math.roundToInt

/**
 * Decodes ExoPlayer video frames into [Bitmap.Config.HARDWARE] frames via an offscreen EGL/GLES20
 * [SurfaceTexture] -> [ImageReader] pipeline so [WallpaperScene] can compose Motion Art inside the
 * rounded cover card on both lock and home screens with zero CPU pixel copies.
 */
internal class WallpaperVideoBridge private constructor(
    private val width: Int,
    private val height: Int,
    private val mainHandler: Handler,
    private val onFrame: (Image, Bitmap) -> Unit,
    private val onFailure: () -> Unit,
) {
    private val thread = HandlerThread("OpenfyWallpaperVideo")
    private lateinit var glHandler: Handler

    @Volatile private var released = false
    @Volatile var inputSurface: Surface? = null
        private set

    private var eglDisplay: EGLDisplay = EGL14.EGL_NO_DISPLAY
    private var eglContext: EGLContext = EGL14.EGL_NO_CONTEXT
    private var eglSurface: EGLSurface = EGL14.EGL_NO_SURFACE
    private var imageReader: ImageReader? = null
    private var surfaceTexture: SurfaceTexture? = null
    private var oesTextureId = 0
    private var program = 0
    private var posHandle = -1
    private var texHandle = -1
    private var texMatrixHandle = -1
    private var samplerHandle = -1
    private val texMatrix = FloatArray(16)
    private val srgb = ColorSpace.get(ColorSpace.Named.SRGB)

    private fun start(): Boolean {
        thread.start()
        glHandler = Handler(thread.looper)
        val ready = CountDownLatch(1)
        var initialized = false
        glHandler.post {
            initialized = runCatching { initGl() }.getOrElse {
                cleanupGl()
                false
            }
            ready.countDown()
        }
        val completed = runCatching { ready.await(1_000L, TimeUnit.MILLISECONDS) }.getOrDefault(false)
        if (!completed || !initialized || inputSurface == null) {
            release()
            return false
        }
        return true
    }

    private fun initGl(): Boolean {
        if (released) return false
        val display = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
        if (display == EGL14.EGL_NO_DISPLAY) return false
        val version = IntArray(2)
        if (!EGL14.eglInitialize(display, version, 0, version, 1)) return false
        eglDisplay = display

        val configAttribs = intArrayOf(
            EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT,
            EGL14.EGL_SURFACE_TYPE, EGL14.EGL_WINDOW_BIT,
            EGL14.EGL_RED_SIZE, 8,
            EGL14.EGL_GREEN_SIZE, 8,
            EGL14.EGL_BLUE_SIZE, 8,
            EGL14.EGL_ALPHA_SIZE, 8,
            EGL14.EGL_NONE,
        )
        val configs = arrayOfNulls<EGLConfig>(1)
        val numConfigs = IntArray(1)
        if (!EGL14.eglChooseConfig(display, configAttribs, 0, configs, 0, 1, numConfigs, 0) || numConfigs[0] == 0) {
            return false
        }
        val config = configs[0] ?: return false

        val contextAttribs = intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, EGL14.EGL_NONE)
        val context = EGL14.eglCreateContext(display, config, EGL14.EGL_NO_CONTEXT, contextAttribs, 0)
        if (context == EGL14.EGL_NO_CONTEXT) return false
        eglContext = context

        val reader = ImageReader.newInstance(
            width,
            height,
            PixelFormat.RGBA_8888,
            MaxImages,
            HardwareBuffer.USAGE_GPU_SAMPLED_IMAGE or HardwareBuffer.USAGE_GPU_COLOR_OUTPUT,
        )
        imageReader = reader

        val surfaceAttribs = intArrayOf(EGL14.EGL_NONE)
        val windowSurface = EGL14.eglCreateWindowSurface(display, config, reader.surface, surfaceAttribs, 0)
        if (windowSurface == EGL14.EGL_NO_SURFACE) return false
        eglSurface = windowSurface

        if (!EGL14.eglMakeCurrent(display, windowSurface, windowSurface, context)) return false

        val textures = IntArray(1)
        GLES20.glGenTextures(1, textures, 0)
        oesTextureId = textures[0]
        if (oesTextureId == 0) return false
        GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, oesTextureId)
        GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_LINEAR)
        GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES20.GL_TEXTURE_MAG_FILTER, GLES20.GL_LINEAR)
        GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES20.GL_TEXTURE_WRAP_S, GLES20.GL_CLAMP_TO_EDGE)
        GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES20.GL_TEXTURE_WRAP_T, GLES20.GL_CLAMP_TO_EDGE)

        program = buildProgram(VertexShader, FragmentShader)
        if (program == 0) return false
        posHandle = GLES20.glGetAttribLocation(program, "aPos")
        texHandle = GLES20.glGetAttribLocation(program, "aTex")
        texMatrixHandle = GLES20.glGetUniformLocation(program, "uTexMatrix")
        samplerHandle = GLES20.glGetUniformLocation(program, "sTex")
        if (posHandle < 0 || texHandle < 0 || texMatrixHandle < 0 || samplerHandle < 0) return false

        val st = SurfaceTexture(oesTextureId)
        st.setDefaultBufferSize(width, height)
        surfaceTexture = st
        inputSurface = Surface(st)

        reader.setOnImageAvailableListener({ r -> acquireImage(r) }, glHandler)
        st.setOnFrameAvailableListener({ renderAvailableFrame() }, glHandler)
        return true
    }

    private fun renderAvailableFrame() {
        if (released) return
        val st = surfaceTexture ?: return
        if (eglDisplay == EGL14.EGL_NO_DISPLAY || eglSurface == EGL14.EGL_NO_SURFACE || eglContext == EGL14.EGL_NO_CONTEXT) return
        if (!EGL14.eglMakeCurrent(eglDisplay, eglSurface, eglSurface, eglContext)) {
            notifyFailure()
            return
        }
        try {
            st.updateTexImage()
            st.getTransformMatrix(texMatrix)
            GLES20.glViewport(0, 0, width, height)
            GLES20.glClearColor(0f, 0f, 0f, 1f)
            GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT)
            GLES20.glUseProgram(program)
            GLES20.glActiveTexture(GLES20.GL_TEXTURE0)
            GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, oesTextureId)
            GLES20.glUniform1i(samplerHandle, 0)
            GLES20.glUniformMatrix4fv(texMatrixHandle, 1, false, texMatrix, 0)

            quadPositions.position(0)
            GLES20.glEnableVertexAttribArray(posHandle)
            GLES20.glVertexAttribPointer(posHandle, 2, GLES20.GL_FLOAT, false, 0, quadPositions)

            quadTexCoords.position(0)
            GLES20.glEnableVertexAttribArray(texHandle)
            GLES20.glVertexAttribPointer(texHandle, 2, GLES20.GL_FLOAT, false, 0, quadTexCoords)

            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
            GLES20.glDisableVertexAttribArray(posHandle)
            GLES20.glDisableVertexAttribArray(texHandle)

            if (!EGL14.eglSwapBuffers(eglDisplay, eglSurface)) {
                notifyFailure()
            }
        } catch (_: RuntimeException) {
            notifyFailure()
        }
    }

    private fun acquireImage(reader: ImageReader) {
        if (released) {
            runCatching { reader.acquireLatestImage()?.close() }
            return
        }
        val image = runCatching { reader.acquireLatestImage() }.getOrNull() ?: return
        val hwBuffer = runCatching { image.hardwareBuffer }.getOrNull()
        val bitmap = if (hwBuffer != null) {
            runCatching { Bitmap.wrapHardwareBuffer(hwBuffer, srgb) }.getOrNull()
        } else null
        if (bitmap == null) {
            image.close()
            return
        }
        mainHandler.post {
            if (released) {
                image.close()
            } else {
                onFrame(image, bitmap)
            }
        }
    }

    private fun notifyFailure() {
        if (released) return
        mainHandler.post {
            if (!released) onFailure()
        }
    }

    fun release() {
        if (released) return
        released = true
        val done = CountDownLatch(1)
        val posted = ::glHandler.isInitialized && glHandler.post {
            cleanupGl()
            done.countDown()
        }
        if (posted) {
            runCatching { done.await(300L, TimeUnit.MILLISECONDS) }
            thread.quitSafely()
        } else {
            cleanupGl()
            if (thread.isAlive) thread.quitSafely()
        }
    }

    private fun cleanupGl() {
        runCatching { surfaceTexture?.setOnFrameAvailableListener(null) }
        runCatching { imageReader?.setOnImageAvailableListener(null, null) }
        runCatching { inputSurface?.release() }
        inputSurface = null
        runCatching { surfaceTexture?.release() }
        surfaceTexture = null
        runCatching { imageReader?.close() }
        imageReader = null

        if (eglDisplay != EGL14.EGL_NO_DISPLAY) {
            if (eglContext != EGL14.EGL_NO_CONTEXT && eglSurface != EGL14.EGL_NO_SURFACE) {
                runCatching { EGL14.eglMakeCurrent(eglDisplay, eglSurface, eglSurface, eglContext) }
            }
            if (oesTextureId != 0) {
                runCatching { GLES20.glDeleteTextures(1, intArrayOf(oesTextureId), 0) }
                oesTextureId = 0
            }
            if (program != 0) {
                runCatching { GLES20.glDeleteProgram(program) }
                program = 0
            }
            runCatching { EGL14.eglMakeCurrent(eglDisplay, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT) }
            if (eglSurface != EGL14.EGL_NO_SURFACE) {
                runCatching { EGL14.eglDestroySurface(eglDisplay, eglSurface) }
                eglSurface = EGL14.EGL_NO_SURFACE
            }
            if (eglContext != EGL14.EGL_NO_CONTEXT) {
                runCatching { EGL14.eglDestroyContext(eglDisplay, eglContext) }
                eglContext = EGL14.EGL_NO_CONTEXT
            }
            runCatching { EGL14.eglTerminate(eglDisplay) }
            eglDisplay = EGL14.EGL_NO_DISPLAY
        }
    }

    companion object {
        private const val MaxImages = 4
        private const val MaxBridgeEdge = 1024

        private const val VertexShader = """
            attribute vec4 aPos;
            attribute vec4 aTex;
            uniform mat4 uTexMatrix;
            varying vec2 vTex;
            void main() {
                gl_Position = aPos;
                vTex = (uTexMatrix * aTex).xy;
            }
        """

        private const val FragmentShader = """
            #extension GL_OES_EGL_image_external : require
            precision mediump float;
            uniform samplerExternalOES sTex;
            varying vec2 vTex;
            void main() {
                gl_FragColor = texture2D(sTex, vTex);
            }
        """

        private val quadPositions: FloatBuffer = floatBuffer(floatArrayOf(
            -1f, -1f,
            1f, -1f,
            -1f, 1f,
            1f, 1f,
        ))

        private val quadTexCoords: FloatBuffer = floatBuffer(floatArrayOf(
            0f, 0f,
            1f, 0f,
            0f, 1f,
            1f, 1f,
        ))

        private fun floatBuffer(values: FloatArray): FloatBuffer =
            ByteBuffer.allocateDirect(values.size * 4)
                .order(ByteOrder.nativeOrder())
                .asFloatBuffer()
                .apply {
                    put(values)
                    position(0)
                }

        private fun compileShader(type: Int, source: String): Int {
            val shader = GLES20.glCreateShader(type)
            if (shader == 0) return 0
            GLES20.glShaderSource(shader, source)
            GLES20.glCompileShader(shader)
            val status = IntArray(1)
            GLES20.glGetShaderiv(shader, GLES20.GL_COMPILE_STATUS, status, 0)
            if (status[0] == 0) {
                GLES20.glDeleteShader(shader)
                return 0
            }
            return shader
        }

        private fun buildProgram(vertexSource: String, fragmentSource: String): Int {
            val vertex = compileShader(GLES20.GL_VERTEX_SHADER, vertexSource)
            if (vertex == 0) return 0
            val fragment = compileShader(GLES20.GL_FRAGMENT_SHADER, fragmentSource)
            if (fragment == 0) {
                GLES20.glDeleteShader(vertex)
                return 0
            }
            val prog = GLES20.glCreateProgram()
            if (prog == 0) {
                GLES20.glDeleteShader(vertex)
                GLES20.glDeleteShader(fragment)
                return 0
            }
            GLES20.glAttachShader(prog, vertex)
            GLES20.glAttachShader(prog, fragment)
            GLES20.glLinkProgram(prog)
            GLES20.glDeleteShader(vertex)
            GLES20.glDeleteShader(fragment)
            val status = IntArray(1)
            GLES20.glGetProgramiv(prog, GLES20.GL_LINK_STATUS, status, 0)
            if (status[0] == 0) {
                GLES20.glDeleteProgram(prog)
                return 0
            }
            return prog
        }

        fun bridgeSize(video: MotionVideo, coverSidePx: Int): Pair<Int, Int> {
            val maxEdge = coverSidePx.coerceIn(2, if (video.height > video.width) 1440 else MaxBridgeEdge)
            val vw = video.width
            val vh = video.height
            if (vw <= 0 || vh <= 0) {
                val even = (maxEdge and 1.inv()).coerceAtLeast(2)
                return even to even
            }
            val scale = minOf(1f, maxEdge.toFloat() / maxOf(vw, vh))
            val w = ((vw * scale).roundToInt() and 1.inv()).coerceAtLeast(2)
            val h = ((vh * scale).roundToInt() and 1.inv()).coerceAtLeast(2)
            return w to h
        }

        fun create(
            video: MotionVideo,
            coverSidePx: Int,
            mainHandler: Handler,
            onFrame: (Image, Bitmap) -> Unit,
            onFailure: () -> Unit,
        ): WallpaperVideoBridge? {
            val (w, h) = bridgeSize(video, coverSidePx)
            val bridge = WallpaperVideoBridge(w, h, mainHandler, onFrame, onFailure)
            return if (bridge.start()) bridge else null
        }
    }
}
