package com.dayora.app.alarm

internal data class AlarmPresentation(val landscape: Boolean, val timeSp: Float) {
    companion object {
        fun forWindow(widthDp: Int, heightDp: Int): AlarmPresentation {
            val landscape = widthDp >= 560 && widthDp > heightDp
            val compact = widthDp <= 360 || heightDp <= 680
            return AlarmPresentation(landscape, if (compact && !landscape) 56f else 62f)
        }

        fun matches(viewKey: String, activeKey: String?, storedKey: String = viewKey) =
            viewKey == activeKey && viewKey == storedKey

        fun snoozeLabel(minutes: Int) = "Snooze · $minutes min"
    }
}
