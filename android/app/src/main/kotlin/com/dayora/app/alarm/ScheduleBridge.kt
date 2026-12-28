package com.dayora.app.alarm

import android.content.Context
import android.media.AudioManager
import android.media.Ringtone
import android.media.RingtoneManager
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.time.*
import java.util.UUID
import kotlin.math.roundToInt

internal fun recurrence(row:JSONObject):Recurrence {
    val days = row.getJSONArray("days")
    return Recurrence(UUID.fromString(row.id), LocalDateTime.parse(row.getString("anchor")),
        ZoneId.of(row.getString("zone")), RepeatRule.valueOf(row.getString("repeat")),
        (0 until days.length()).map { DayOfWeek.of(days.getInt(it)) }.toSet())
}

// Since when a reminder has been on with its present times. A time that passed while it was off,
// or before it was set, is not due. Turning it off and on again in between changes nothing.
internal data class Watch(val timing:String, val from:Long, val off:Long?=null) {
    companion object {
        fun follow(old:Watch?, timing:String, on:Boolean, now:Long, today:Long?):Watch = when {
            old==null || old.timing!=timing -> Watch(timing,now,if(on) null else now)
            !on -> if(old.off==null) old.copy(off=now) else old
            old.off==null -> old
            today!=null && today>old.off && today<=now -> Watch(timing,now)
            else -> old.copy(off=null)
        }
    }
}

// Reminders of the day, also those without a notification. It only reads the calendar: nothing is
// scheduled or cancelled here.
internal fun Engine.plan(day:JSONObject, time:Long):JSONObject {
    val from=day.getLong("from")
    val to=day.getLong("to")
    val rows=day.getJSONArray("rows")
    val known=db.optJSONObject("watch") ?: JSONObject()
    val watch=JSONObject()
    val plan=JSONObject()
    for(i in 0 until rows.length()) runCatching {
        val row=rows.getJSONObject(i)
        val times=recurrence(row).around(Instant.ofEpochMilli(from),Instant.ofEpochMilli(to))
        val old=known.optJSONObject(row.id)?.let {
            Watch(it.getString("timing"),it.getLong("from"),if(it.has("off")) it.getLong("off") else null)
        }
        val today=times.map {it.due.toEpochMilli()}.firstOrNull {it in from until to}
        val timing=listOf("anchor","zone","repeat","days").joinToString("|") {row.getString(it)}
        val now=Watch.follow(old,timing,row.optBoolean("enabled"),time,today)
        watch.put(row.id,JSONObject().put("timing",now.timing).put("from",now.from).putOpt("off",now.off))
        plan.put(row.id,JSONArray(times.map {
            JSONObject().put("occurrence",it.id.toString()).put("at",it.due.toEpochMilli())
                .put("counts",it.due.toEpochMilli()>=now.from)
        }))
    }
    db.put("watch",watch)
    return plan
}

internal fun Engine.schedule(row:JSONObject, after:Long) {
    val next = recurrence(row).next(Instant.ofEpochMilli(after)) ?: return
    val id = next.id.toString()
    if (db.optJSONObject("completed")?.optBoolean(id)==true) {
        schedule(row,next.due.toEpochMilli())
        return
    }
    val old = records.optJSONObject(id)
    if (old != null && old.state !in setOf("cancelled","replaced")) return
    val serial = db.optInt("serial",2000)+1
    db.put("serial",serial)
    val alarm = row.getString("type")=="alarm"
    val r = JSONObject().put("id",id).put("occurrence",id).put("definition",row)
        .put("schedule",row.id).put("generation",serial).put("notification",serial)
        .put("at",next.due.toEpochMilli()).put("nominal",next.due.toEpochMilli())
        .put("title",row.getString("title")).put("message",row.optString("message"))
        .put("persistent",alarm).put("fallback",false).put("tone",row.optString("tone","alarm"))
        .put("vibrate",row.optBoolean("vibrate",true)).put("snooze",row.optInt("snooze",5))
        .put("timeout",row.optInt("stop",0)*60).put("created",now()).put("attempts",0)
    require(r.getInt("snooze") in setOf(5,10,15,30) && r.getInt("timeout") in setOf(0,300,600,900,1200,1800))
    try { arm(r) } catch (e:Fault) { if(r.optString("status")!="blocked") throw e }
}

internal class ScheduleBridge(private val c:Context, messenger:BinaryMessenger) {
    private val audio = c.getSystemService(AudioManager::class.java)
    private var preview:Ringtone? = null
    private val previewHandler = Handler(Looper.getMainLooper())
    private val finishPreview = Runnable { stopPreview() }
    private val channel = MethodChannel(messenger,"dayora/schedules/v1")
    private val changed:()->Unit = { channel.invokeMethod("changed",null) }
    private val preferences = c.getSharedPreferences("schedule-device",Context.MODE_PRIVATE)
    private val device = preferences.getString("id",null) ?: UUID.randomUUID().toString().also {
        check(preferences.edit().putString("id",it).commit())
    }

    init {
        channel.setMethodCallHandler { call,result ->
            try {
                result.success(handle(call.method,JSONObject(call.arguments as String)).toString())
            } catch (_:Exception) { result.error("schedule","Scheduling unavailable",null) }
        }
        Changes.listener = changed
    }

    fun dispose() {
        stopPreview()
        channel.setMethodCallHandler(null)
        if(Changes.listener===changed) Changes.listener=null
    }

    fun stopPreview() {
        previewHandler.removeCallbacks(finishPreview)
        preview?.stop()
        preview=null
    }

    private fun handle(method:String, args:JSONObject):JSONObject {
        val e = Engine(c,true)
        val db = e.db
        val owner = args.optString("owner")
        if(method=="bind") {
            if(owner.isNotEmpty()) UUID.fromString(owner)
            stopPreview()
            if(db.optString("owner")!=owner) {
                for(id in e.records.keys().asSequence().toList()) {
                    val r=e.records.getJSONObject(id)
                    if(r.state in Policy.live) e.finish(r,"cancelled")
                    e.records.remove(id)
                }
                val events=db.getJSONArray("events")
                if(db.has("owner")) db.put("pending."+db.getString("owner"),events)
                db.put("events",db.remove("pending."+owner) ?: JSONArray())
                db.remove("open")
                db.put("owner",owner).remove("completed")
                db.remove("watch")
            }
            db.put("scope",args.getString("scope"))
            e.save()
        }
        if(method=="previewStop") stopPreview()
        if(method=="preview") {
            stopPreview()
            preview=RingtoneManager.getRingtone(c,RingtoneManager.getDefaultUri(
                if(args.optString("tone")=="notification") RingtoneManager.TYPE_NOTIFICATION else RingtoneManager.TYPE_ALARM))
            preview?.play()
            previewHandler.postDelayed(finishPreview, 4_000L)
        }
        val stream=AudioManager.STREAM_ALARM
        val max=audio.getStreamMaxVolume(stream)
        if(method=="increase" && !audio.isVolumeFixed && max>0) {
            audio.setStreamVolume(stream,(max*0.8).roundToInt().coerceIn(1,max),0)
        }
        val info=JSONObject().put("device",device).put("zone",ZoneId.systemDefault().id)
            .put("volume",audio.getStreamVolume(stream)).put("maximum",max).put("fixed",audio.isVolumeFixed)
            .put("exact",e.exact).put("full",e.alerts.full).put("standard",e.alerts.available(false))
            .put("alarm",e.alerts.available(true))
        if(method=="next") {
            val next=recurrence(args.getJSONObject("row")).next(Instant.now())
            if(next!=null) info.put("at",next.due.toEpochMilli()).put("occurrence",next.id.toString())
        }
        if(method!="sync") return info
        require(owner.isNotEmpty() && db.optString("owner")==owner && db.getString("scope")==args.getString("scope"))
        val events=db.getJSONArray("events")
        while(events.length()>0 && events.getJSONObject(0).getLong("seq")<=args.optLong("ack")) events.remove(0)
        val completed=args.getJSONObject("completed")
        db.put("completed",completed)
        val rows=args.getJSONArray("rows")
        val wanted=(0 until rows.length()).map {rows.getJSONObject(it)}.associateBy {it.id}
        for(id in e.records.keys().asSequence().toList()) {
            val r=e.records.getJSONObject(id)
            val row=wanted[r.getString("schedule")]
            if(completed.optBoolean(id) || row==null || row.toString()!=r.getJSONObject("definition").toString()) {
                if(r.state in Policy.live) e.finish(r,"cancelled")
                e.records.remove(id)
            }
        }
        args.optJSONObject("day")?.let { info.put("due",e.plan(it,now())) }
        val open = db.remove("open") as? String
        if (open!=null) {
            e.records.optJSONObject(open)?.let {
                if(it.state=="posted" || it.state=="dismissed") info.put("open",it.getString("schedule")).put("selected",open)
            }
        }
        e.save()
        e.reconcile(open=true)
        for(row in wanted.values) e.schedule(row,now())
        val states=JSONArray()
        for(id in e.records.keys()) {
            val r=e.records.getJSONObject(id)
            states.put(JSONObject().put("id",r.getString("schedule")).put("occurrence",id)
                .put("status",r.state).put("at",r.getLong("at")).put("generation",r.gen))
        }
        return info.put("states",states).put("events",events)
    }
}
