package com.dayora.app.alarm

internal object Policy {
    val live = setOf("arming","scheduled","starting","playing","posted","blocked")
    fun valid(at: Long, now: Long, snooze: Int, timeout: Int) =
        at > now && at <= now + 31536000000L && snooze in setOf(5,10,15,30) &&
            timeout in setOf(15,60,180,300,600)
    fun accepts(generation: Long, received: Long, state: String) =
        generation == received && state == "scheduled"
    fun recovery(at: Long, now: Long) = if (at > now) "arming" else "missed"
    // Android delivers a moment after the set time and AlarmReceiver accepts it for a minute.
    // Until then the open app must not call it missed, because that would cancel it.
    fun delivering(state: String, at: Long, now: Long) = state == "scheduled" && now - at in 0..60000

    fun denial(notifications:Boolean, exact:Boolean, persistent:Boolean, fallback:Boolean):String? = when {
        !notifications -> "notifications"
        !exact && (persistent || !fallback) -> "exact"
        else -> null
    }
    fun playbackBusy(states:List<String?>) = states.any { it=="starting" || it=="playing" }
    fun canAct(state:String) = state in setOf("playing","posted","starting")
    fun announces(state:String) = state in setOf("stopped","dismissed","timedOut","snoozed","completed")
    fun snoozeAt(time:Long, minutes:Int) = time + minutes * 60000L
    fun acknowledged(seq:Long, through:Long) = seq <= through
}
