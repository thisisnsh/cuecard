package com.thisisnsh.cuecard.android.models

import kotlinx.serialization.Serializable

/**
 * When a set timer changes color: one while there's time, another from
 * `warningSeconds` left, and a third from zero on into overtime. The colors
 * are the theme's. With no timer set it counts up in the normal one.
 */
@Serializable
data class TimerStyle(
    /** Time left when the warning color starts. Zero skips the warning. */
    val warningSeconds: Int = 10
) {
    /** The stage with `remaining` seconds left of `duration`. */
    fun stage(remaining: Int, duration: Int): TimerStage = when {
        duration <= 0 -> TimerStage.NORMAL
        remaining <= 0 -> TimerStage.OVERTIME
        remaining <= warningSeconds -> TimerStage.WARNING
        else -> TimerStage.NORMAL
    }

    companion object {
        val DEFAULT = TimerStyle()
    }
}
