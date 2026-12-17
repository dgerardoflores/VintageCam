package com.vintagecam.android

import org.junit.Assert.*
import org.junit.Test

class RecipeHistoryTest {
    @Test fun sliderBurstIsOneUndoStep() {
        val h = RecipeHistory<Int>()
        h.record(0, 1, 100, true)
        h.record(1, 2, 200, true)
        assertEquals(0, h.undo(2))
        assertFalse(h.canUndo)
        assertEquals(2, h.redo(0))
    }
    @Test fun newEditClearsRedoAndBoundsHistory() {
        val h = RecipeHistory<Int>(2)
        h.record(0, 1, 0)
        h.record(1, 2, 1)
        h.record(2, 3, 2)
        assertEquals(2, h.undo(3))
        h.record(2, 4, 3)
        assertFalse(h.canRedo)
        assertEquals(2, h.undo(4))
        assertEquals(1, h.undo(2))
        assertFalse(h.canUndo)
    }
}
