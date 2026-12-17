package com.vintagecam.android

import com.vintagecam.android.filters.analysis.SceneAnalysis
import com.vintagecam.android.filters.analysis.SceneProfile

import org.junit.Assert.*
import org.junit.Test

class SceneAnalysisTest {
    @Test fun darkScenesReduceGrain() {
        val scene = SceneAnalysis.analyze(IntArray(64) { 0xff101010.toInt() })
        assertEquals("Luz baja", scene.scene)
        assertTrue(scene.grainScale < 0.3f)
        assertEquals("nightFlash", scene.recommended.first())
    }
    @Test fun brightAndGreenScenesAreBounded() {
        assertEquals("Luz intensa", SceneAnalysis.analyze(IntArray(32) { 0xffeeeeee.toInt() }).scene)
        assertEquals("Verdes", SceneAnalysis.analyze(IntArray(32) { 0xff208020.toInt() }).scene)
        assertEquals(SceneProfile(), SceneAnalysis.analyze(intArrayOf()))
    }
}
