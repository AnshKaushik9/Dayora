# Native alarm engine

The Kotlin code in `android/app/src/main/kotlin/com/dayora/app/alarm` schedules, shows and rings. It works without Flutter.

## Production

The dayora/schedules/v1 channel binds an account scope, accepts eligible schedules and acknowledges native events after local persistence. A separate AtomicFile holds production records. Immutable pending intents identify an occurrence and generation. The debug bridge stays behind the debuggable flag. Playback uses an alarm foreground service before requesting focus. A zero production timeout keeps the player running until an action, loss of focus or system interruption. The debug timeout remains bounded.

Exact access and notifications are required. Android may suppress full-screen presentation, defer delivery in idle or prevent execution after force-stop. Boot recovery reconciles stored schedules and skips overdue playback. Review [alarms](https://developer.android.com/develop/background-work/services/alarms), [notifications](https://developer.android.com/develop/ui/views/notifications/build-notification), [foreground services](https://developer.android.com/develop/background-work/services/fgs/service-types), [full-screen restrictions](https://developer.android.com/about/versions/14/behavior-changes-14) and [audio focus](https://developer.android.com/media/optimize/audio-focus).

## Ended single alarms

Scheduling, delivery and playback are unchanged. After each `sync`, a state of `stopped`, `dismissed` or `timedOut` for an alarm set to ONCE makes Flutter save `enabled=false` through the normal schedule command. Native drops a record when its row changes, and Flutter compares the row again in the saving transaction, so an earlier stop cannot turn off an edited alarm. Records persist, so this also applies after a restart. Repeating alarms, reminders and Snooze are not affected. Missed, interrupted and failed alarms stay on.

When a delivery is stopped, dismissed, timed out, snoozed or completed, the engine saves it and then calls `changed` on `dayora/schedules/v1` if the app is open. The call carries no data and only asks for a reconcile. Resuming the app also reconciles, including offline.

## Day plan and opened notifications

`sync` accepts `day` (`from`, `to`, reminder rows) and answers with `due`: per reminder its time today and the next one, or its only time. `counts` is false for a time that passed before the reminder was set or while it was off (`Watch`, stored as `watch`, cleared when the account changes). This only reads the calendar. It arms, cancels and records nothing.

Opening a reminder's notification now ends it as `dismissed`, as a swipe does, before the app opens. Neither completes the reminder. Alarm scheduling, playback, Snooze and Stop are unchanged. Reminders have no Snooze.

## A due alarm and the open app

An earlier version called `reconcile()` in `sync`, which marked a `scheduled` record as `missed` as soon as its time had passed, and `finish` cancelled it. If this ran before `AlarmReceiver`, nothing was delivered. `sync` now calls `reconcile(open=true)`, which leaves a `scheduled` record alone for 60 seconds after its time (`Policy.delivering`). That is as long as the receiver accepts a delivery. After that it is `missed` as before. `Recovery` (restart, update, clock, permission) is unchanged.

## Alarm screen

AlarmActivity now has its own source file and an adaptive native ScrollView. It uses the dark wordmark and DM Sans, real occurrence data and device clock format. Portrait separates branding, centered details and bottom actions. Wide landscape uses two columns. Recreated activities read the same current occurrence and never start playback. Buttons compare the captured generation-specific key, current service key and stored record before dispatching existing actions. System insets are applied on modern edge-to-edge Android. Launcher identity and service logic are unchanged.

## Debug channel

Used by the alarm lab in debug builds. It has its own two records and never touches those of an account.

MethodChannel com.dayora.app/alarms. Every call carries integer version 1. Responses contain ok, code and a JSON snapshot string data with records keyed by synthetic slot A or B, capabilities and events. Errors may omit data. schedule creates a UUID occurrence and new generation. replace requires current generation and creates a fresh occurrence. snooze advances generation only. cancel, stop and snooze require slot and generation. cancelAll disarms both. getAlarm, listAlarms, getCapabilities, getPendingEvents and reconcile expose snapshots. acknowledgeEvents removes through an event sequence. No user identity. Future production must scope IDs, native cleanup and bridge access to verified accounts.

Exact RTC_WAKEUP for user-selected one-shot times. Only Standard can explicitly accept inexact fallback. Persistent needs notifications and exact access. Full-screen unavailable means actionable notification. No guaranteed visibility. No boot playback.

Official Android references reviewed
- [alarms](https://developer.android.com/develop/background-work/services/alarms)
- [restrictions-bg-start](https://developer.android.com/develop/background-work/services/fgs/restrictions-bg-start)
- [service-types](https://developer.android.com/develop/background-work/services/fgs/service-types)
- [behavior-changes-14](https://developer.android.com/about/versions/14/behavior-changes-14)
- [behavior-changes-15](https://developer.android.com/about/versions/15/behavior-changes-15)
- [notification-permission](https://developer.android.com/develop/ui/compose/notifications/notification-permission)
- [audio-focus](https://developer.android.com/media/optimize/audio-focus)

### Behaviour

MainActivity attaches AlarmBridge only in debuggable applications. Alarm Lab and actions require kDebugMode. Receivers, foreground service and native activities are registered in the main manifest and not exported. Explicit immutable pending intents use an action and dayora://test/slot/generation. Only system recovery actions are accepted. No externally exported scheduling endpoint.

Engine serializes calls on the app main looper. Small private AtomicFile in noBackupFilesDir holds at most two synthetic records and the latest 100 events. Sync before finishWrite. Each slot stores id, occurrence, generation, created/updated times, at (UTC epoch ms, future within 365 days), title (1–64), message (0–160), persistent, vibration flag vibrate, system tone, fallback consent, snooze (5/10/15/30 minutes), timeout (15 test or 60/180/300/600 seconds), attempts, trigger, mode and status. Never enter personal data. Acknowledge through seq inclusively. Event at is observation time, target is due time and trigger is receiver time.

Call schedule or replace with the above input fields and current generation (zero initially). Slot id required for single lookup. Failure codes include invalid, missing, version, unsupported, stale, duplicate, notifications, exact, permission, scheduling, unavailable and storage. Permission actions notifications, exactAccess and screenAccess require deliberate input. Refresh on resume.

Persist arming before AlarmManager submission, scheduled after return. Replacement first terminates old generation. Cancel commits cancelled before native removal. Snooze ends playback then advances generation for same occurrence. A crash between termination and rearming leaves a terminal record requiring explicit resubmission. Reconcile reissues eligible arming, blocked and scheduled future times using the same identity. Overdue recovery marks missed, while an actual delayed broadcast arriving first records actual time. Absolute times survive zone changes. Normal post-unlock boot, time/zone changes, package replacement, permission grant and resume reconcile. No direct boot, force-stop, power-off or OEM delivery guarantee.

Standard uses test.standard default importance and actionable dismissible notification. posting → posted indicates submission only. Persistent uses test.audio high importance with silent channel, native controls and optional full-screen content. First starting or playing record wins. Overlap records busy without queue or competing audio. Starting → playing after foreground promotion, transient focus and system alarm MediaPlayer start. ASYNC preparation has a ten-second guard. Elapsed time deadline checks every 500 ms during playback. MediaPlayer holds partial wake lock only while playing for screen-off audio. Optional vibration. Stop, snooze, timeout, errors and focus loss release resources. No volume override. Stop never completes a task. Failed starts and interrupted playback are terminal. Activity uses local DM Sans and fixed dark presentation. No lock bypass.

### Platform rules

API 26+ channel availability gates both modes. Android 13+ requires POST_NOTIFICATIONS for the visible controls the alarm lab requires. Android 12+ checks SCHEDULE_EXACT_ALARM. Use setExactAndAllowWhileIdle for both precise modes without alarm-clock UI. Explicit fallback uses setAndAllowWhileIdle only for Standard. User-requested exact delivery can qualify for background foreground-service start. Catch denial. Manifest declares FOREGROUND_SERVICE and mediaPlayback type with FOREGROUND_SERVICE_MEDIA_PLAYBACK for 34+. USE_FULL_SCREEN_INTENT checked via canUseFullScreenIntent on 34+. VIBRATE and WAKE_LOCK support active playback. RECEIVE_BOOT_COMPLETED restores future triggers only. Android 15+ forbids boot-started media playback and requires top app or foreground service for focus. No BOOT playback. No DND bypass.
