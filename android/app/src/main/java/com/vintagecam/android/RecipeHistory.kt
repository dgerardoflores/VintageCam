package com.vintagecam.android

/** Bounded, in-memory history. Slider changes within a burst share one undo step. */
class RecipeHistory<T>(private val capacity: Int = 50) {
    private val past = ArrayDeque<T>()
    private val future = ArrayDeque<T>()
    private var lastChange: Long? = null

    val canUndo get() = past.isNotEmpty()
    val canRedo get() = future.isNotEmpty()

    fun record(previous: T, next: T, timeMs: Long, coalesce: Boolean = false) {
        if (previous == next) return
        val last = lastChange
        if (!coalesce || last == null || timeMs < last || timeMs - last > 400) {
            past.addLast(previous)
            while (past.size > capacity.coerceAtLeast(1)) past.removeFirst()
        }
        future.clear()
        lastChange = if (coalesce) timeMs else null
    }

    fun undo(current: T): T? {
        val previous = past.removeLastOrNull() ?: return null
        future.addLast(current)
        lastChange = null
        return previous
    }

    fun redo(current: T): T? {
        val next = future.removeLastOrNull() ?: return null
        past.addLast(current)
        lastChange = null
        return next
    }

    fun clear() {
        past.clear()
        future.clear()
        lastChange = null
    }
}
