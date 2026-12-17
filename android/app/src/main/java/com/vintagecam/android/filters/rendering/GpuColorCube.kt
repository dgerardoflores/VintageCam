package com.vintagecam.android.filters.rendering

import com.vintagecam.android.filters.color.ColorLut

import android.graphics.Bitmap
import android.opengl.EGL14
import android.opengl.GLES30 as GL
import android.opengl.GLUtils
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * Optional offscreen ES 3 color pass. Returns null on unsupported drivers or oversized images.
 * The CPU renderer remains the reference and handles the remaining optical effects.
 */
internal object GpuColorCube {
    private const val vertex = """#version 300 es
    out vec2 uv;
    void main() {
        uv = vec2(float((gl_VertexID << 1) & 2), float(gl_VertexID & 2));
        gl_Position = vec4(uv * 2.0 - 1.0, 0.0, 1.0);
    }"""
    private const val fragment = """#version 300 es
    precision highp float;
    precision highp sampler3D;
    uniform sampler2D sourceImage;
    uniform sampler3D cube;
    in vec2 uv;
    out vec4 result;
    vec3 decodeSRGB(vec3 v) {
        return mix(v / 12.92, pow((v + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), v));
    }
    vec3 encodeSRGB(vec3 v) {
        v = clamp(v, 0.0, 1.0);
        return mix(v * 12.92, 1.055 * pow(v, vec3(1.0/2.4)) - 0.055, step(vec3(0.0031308), v));
    }
    void main() {
        vec4 p = texture(sourceImage, uv);
        vec3 linear = decodeSRGB(p.rgb);
        vec3 mapped = texture(cube, (linear * 32.0 + 0.5) / 33.0).rgb;
        result = vec4(encodeSRGB(mapped), p.a);
    }"""

    private fun shader(type: Int, source: String): Int {
        val shader = GL.glCreateShader(type)
        check(shader != 0)
        GL.glShaderSource(shader, source)
        GL.glCompileShader(shader)
        val status = IntArray(1)
        GL.glGetShaderiv(shader, GL.GL_COMPILE_STATUS, status, 0)
        if (status[0] == 0) {
            GL.glDeleteShader(shader)
            error("Shader compilation failed")
        }
        return shader
    }

    @Synchronized fun apply(input: Bitmap, lut: ColorLut): Bitmap? {
        if (input.width.toLong() * input.height > 4_000_000 || input.config != Bitmap.Config.ARGB_8888 ||
            input.hasAlpha()) return null
        val display = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
        if (display == EGL14.EGL_NO_DISPLAY) return null
        val previousDisplay = EGL14.eglGetCurrentDisplay()
        val previousContext = EGL14.eglGetCurrentContext()
        val previousDraw = EGL14.eglGetCurrentSurface(EGL14.EGL_DRAW)
        val previousRead = EGL14.eglGetCurrentSurface(EGL14.EGL_READ)
        var context = EGL14.EGL_NO_CONTEXT
        var surface = EGL14.EGL_NO_SURFACE
        var initialized = false
        return try {
            val version = IntArray(2)
            check(EGL14.eglInitialize(display, version, 0, version, 1))
            initialized = true
            val configs = arrayOfNulls<android.opengl.EGLConfig>(1)
            val count = IntArray(1)
            val attributes = intArrayOf(EGL14.EGL_RENDERABLE_TYPE, 0x40, EGL14.EGL_SURFACE_TYPE,
                EGL14.EGL_PBUFFER_BIT, EGL14.EGL_RED_SIZE, 8, EGL14.EGL_GREEN_SIZE, 8,
                EGL14.EGL_BLUE_SIZE, 8, EGL14.EGL_ALPHA_SIZE, 8, EGL14.EGL_NONE)
            check(EGL14.eglChooseConfig(display, attributes, 0, configs, 0, 1, count, 0) && count[0] > 0)
            context = EGL14.eglCreateContext(display, configs[0], EGL14.EGL_NO_CONTEXT,
                intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 3, EGL14.EGL_NONE), 0)
            check(context != EGL14.EGL_NO_CONTEXT)
            surface = EGL14.eglCreatePbufferSurface(display, configs[0],
                intArrayOf(EGL14.EGL_WIDTH, input.width, EGL14.EGL_HEIGHT, input.height, EGL14.EGL_NONE), 0)
            check(surface != EGL14.EGL_NO_SURFACE && EGL14.eglMakeCurrent(display, surface, surface, context))
            val limit = IntArray(1)
            GL.glGetIntegerv(GL.GL_MAX_TEXTURE_SIZE, limit, 0)
            check(input.width <= limit[0] && input.height <= limit[0])
            val vs = shader(GL.GL_VERTEX_SHADER, vertex)
            val fs = shader(GL.GL_FRAGMENT_SHADER, fragment)
            val program = GL.glCreateProgram()
            GL.glAttachShader(program, vs); GL.glAttachShader(program, fs); GL.glLinkProgram(program)
            GL.glGetProgramiv(program, GL.GL_LINK_STATUS, limit, 0)
            check(limit[0] != 0)
            GL.glUseProgram(program)
            val textures = IntArray(2)
            GL.glGenTextures(2, textures, 0)
            GL.glActiveTexture(GL.GL_TEXTURE0)
            GL.glBindTexture(GL.GL_TEXTURE_2D, textures[0])
            GL.glTexParameteri(GL.GL_TEXTURE_2D, GL.GL_TEXTURE_MIN_FILTER, GL.GL_NEAREST)
            GL.glTexParameteri(GL.GL_TEXTURE_2D, GL.GL_TEXTURE_MAG_FILTER, GL.GL_NEAREST)
            GL.glTexParameteri(GL.GL_TEXTURE_2D, GL.GL_TEXTURE_WRAP_S, GL.GL_CLAMP_TO_EDGE)
            GL.glTexParameteri(GL.GL_TEXTURE_2D, GL.GL_TEXTURE_WRAP_T, GL.GL_CLAMP_TO_EDGE)
            GLUtils.texImage2D(GL.GL_TEXTURE_2D, 0, input, 0)
            GL.glUniform1i(GL.glGetUniformLocation(program, "sourceImage"), 0)
            GL.glActiveTexture(GL.GL_TEXTURE1)
            GL.glBindTexture(GL.GL_TEXTURE_3D, textures[1])
            for (parameter in intArrayOf(GL.GL_TEXTURE_MIN_FILTER, GL.GL_TEXTURE_MAG_FILTER))
                GL.glTexParameteri(GL.GL_TEXTURE_3D, parameter, GL.GL_LINEAR)
            for (parameter in intArrayOf(GL.GL_TEXTURE_WRAP_S, GL.GL_TEXTURE_WRAP_T, GL.GL_TEXTURE_WRAP_R))
                GL.glTexParameteri(GL.GL_TEXTURE_3D, parameter, GL.GL_CLAMP_TO_EDGE)
            GL.glTexImage3D(GL.GL_TEXTURE_3D, 0, GL.GL_RGB16F, 33, 33, 33, 0, GL.GL_RGB, GL.GL_FLOAT, lut.textureFloats())
            GL.glUniform1i(GL.glGetUniformLocation(program, "cube"), 1)
            GL.glDisable(GL.GL_DITHER)
            GL.glViewport(0, 0, input.width, input.height)
            GL.glDrawArrays(GL.GL_TRIANGLES, 0, 3)
            val bytes = ByteBuffer.allocateDirect(input.width * input.height * 4).order(ByteOrder.nativeOrder())
            GL.glReadPixels(0, 0, input.width, input.height, GL.GL_RGBA, GL.GL_UNSIGNED_BYTE, bytes)
            check(GL.glGetError() == GL.GL_NO_ERROR)
            val pixels = IntArray(input.width * input.height)
            for (i in pixels.indices) {
                val offset = i * 4
                pixels[i] = android.graphics.Color.argb(bytes.get(offset+3).toInt() and 255,
                    bytes.get(offset).toInt() and 255, bytes.get(offset+1).toInt() and 255,
                    bytes.get(offset+2).toInt() and 255)
            }
            Bitmap.createBitmap(pixels, input.width, input.height, Bitmap.Config.ARGB_8888).apply { setHasAlpha(false) }
        } catch (_: RuntimeException) {
            null
        } finally {
            if (initialized) {
                EGL14.eglMakeCurrent(display, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
                if (surface != EGL14.EGL_NO_SURFACE) EGL14.eglDestroySurface(display, surface)
                if (context != EGL14.EGL_NO_CONTEXT) EGL14.eglDestroyContext(display, context)
                EGL14.eglTerminate(display)
            }
            if (previousDisplay != EGL14.EGL_NO_DISPLAY)
                EGL14.eglMakeCurrent(previousDisplay, previousDraw, previousRead, previousContext)
        }
    }
}
