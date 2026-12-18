package com.vintagecam.android

import org.junit.Assert.assertEquals
import org.junit.Test

class VideoEditsTest {
    @Test fun trimsRemainOrderedAndBounded() {
        val edits = VideoEdits(start = 2f, end = -1f, speed = 7f, volume = 3f).validated()
        assertEquals(0.99f, edits.start, 0.0001f)
        assertEquals(1f, edits.end, 0.0001f)
        assertEquals(1f, edits.speed, 0.0001f)
        assertEquals(1f, edits.volume, 0.0001f)
    }

    @Test fun supportedSpeedsAndFormatsArePreserved() {
        for (speed in listOf(0.5f, 1f, 1.5f, 2f)) {
            val edits = VideoEdits(start = 0.2f, end = 0.8f, speed = speed, format = CropRatio.STORY)
            assertEquals(edits, edits.validated())
        }
    }
}
