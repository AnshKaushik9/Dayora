package com.dayora.app.alarm

import android.app.*
import android.content.*
import android.os.*
import android.net.Uri
import org.json.JSONObject
import android.util.AtomicFile
import java.io.File
import java.util.UUID
import org.json.JSONArray

internal fun now() = System.currentTimeMillis()
internal val JSONObject.id get() = getString("id")
internal val JSONObject.gen get() = getLong("generation")
internal val JSONObject.state get() = getString("status")
internal val JSONObject.persistent get() = getBoolean("persistent")
internal val JSONObject.key get() = "$id/$gen"
internal fun checkPoc(ok: Boolean, code: String) { if (!ok) throw Fault(code) }
internal class Fault(val code: String): Exception()

// Tells an open app that a delivery ended. Durable state stays in the file.
internal object Changes { var listener:(()->Unit)? = null }

// All entry points run on the same Android main looper. Never cache a mutable snapshot.
internal class Engine(val c: Context, val production:Boolean=false) {
    val host = if (production) "schedule" else "test"
    init {
        require(production || c.applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE != 0)
    }
    private val file = AtomicFile(File(c.noBackupFilesDir,if(production) "schedules-v1" else "test-alarms-v1"))
    val db = try {
        JSONObject(String(file.readFully()))
    } catch (_: java.io.FileNotFoundException) {
        checkPoc(!file.baseFile.exists(),"storage")
        JSONObject().put("records",JSONObject()).put("events",JSONArray())
    }
    val records = db.getJSONObject("records")
    private val events = db.getJSONArray("events")
    private val manager = c.getSystemService(AlarmManager::class.java)
    val alerts = Alerts(c,production)
    val exact get() = Build.VERSION.SDK_INT < 31 || manager.canScheduleExactAlarms()
    fun snapshot() = db.put("exact",exact).put("standard",alerts.available(false))
        .put("persistent",alerts.available(true)).put("fullScreen",alerts.full).toString()

    fun save() {
        val stream = file.startWrite()
        try {
            stream.write(db.toString().toByteArray())
            stream.fd.sync()
            file.finishWrite(stream)
        } catch(e: Exception) { file.failWrite(stream); throw Fault("storage") }
    }
    fun record(r: JSONObject, status: String) {
        val time = now()
        r.put("status",status).put("updated",time)
        records.put(r.id,r)
        val seq = db.optLong("seq")+1
        db.put("seq",seq)
        events.put(JSONObject().put("schedule",r.optString("schedule")).put("seq",seq).put("id",r.id).put("generation",r.gen)
            .put("occurrence",r.getString("occurrence")).put("status",status)
            .put("at",time).put("target",r.getLong("at")).put("mode",r.optString("mode"))
            .put("trigger",r.optLong("trigger")).put("persistent",r.persistent))
        while(!production && events.length()>100) events.remove(0)
        save()
        if(production && Policy.announces(status)) Changes.listener?.invoke()
    }
    fun current(id:String, generation:Long):JSONObject {
        val r = records.optJSONObject(id) ?: throw Fault("missing")
        checkPoc(r.gen==generation,"stale")
        return r
    }
    private fun pending(r:JSONObject) = PendingIntent.getBroadcast(c,0,
        Intent(c,AlarmReceiver::class.java).setAction("fire").setData(Uri.parse("dayora://$host/${r.key}")),
        PendingIntent.FLAG_IMMUTABLE)

    fun arm(r:JSONObject) {
        val precise=exact
        val priorMode=r.optString("mode")
        Policy.denial(alerts.available(r.persistent),precise,r.persistent,r.getBoolean("fallback"))?.let {
            if(r.optString("status")!="blocked")record(r,"blocked")
            throw Fault(it)
        }
        r.put("mode",if(precise)"exact" else "inexact")
        if(r.optString("status")!="scheduled" || priorMode!=r.optString("mode"))record(r,"arming")
        try {
            val at=r.getLong("at")
            if(precise) manager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP,at,pending(r))
            else manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP,at,pending(r))
        } catch(e:Exception) {
            record(r,"blocked")
            throw Fault(if(e is SecurityException)"permission" else "scheduling")
        }
        if(r.optString("status")!="scheduled")record(r,"scheduled")
    }
    fun finish(r:JSONObject,status:String) {
        try { record(r,status) } finally {
            AlarmPlaybackService.release(r.key)
            alerts.remove(r)
            manager.cancel(pending(r))
            if(production && status=="missed") schedule(r.getJSONObject("definition"),now())
        }
    }
    fun action(r:JSONObject,op:String) {
        if (production && op=="complete" && !r.persistent && r.state=="posted") {
            finish(r,"completed")
            return
        }
        if(op=="cancel") { if(r.state in Policy.live) finish(r,"cancelled");return }
        if(op=="stop" && r.state=="stopped")return
        checkPoc(Policy.canAct(r.state),"stale")
        when(op){
            "stop" -> finish(r,"stopped")
            "dismiss" -> if(r.state=="posted")finish(r,"dismissed")
            "snooze" -> {
                finish(r,"snoozed")
                r.put("generation",r.gen+1).put("at",Policy.snoozeAt(now(),r.getInt("snooze"))).remove("trigger")
                arm(r)
            }
            else -> throw Fault("unsupported")
        }
    }
    fun reconcile(open:Boolean=false) {
        for(id in records.keys().asSequence().toList()){
            val r=records.optJSONObject(id) ?: continue
            if(open && Policy.delivering(r.state,r.getLong("at"),now())) continue
            when(r.state){
                "arming","scheduled","blocked" -> if(Policy.recovery(r.getLong("at"),now())=="missed") finish(r,"missed")
                    else try {arm(r)}catch(e:Fault){if(e.code=="storage")throw e}
                "posting" -> finish(r,"interrupted")
                "playing","starting" -> if(AlarmPlaybackService.active!=r.key &&
                    (r.state=="playing" || now()-r.getLong("updated")>10000)) finish(r,"interrupted")
            }
        }
    }
    fun call(op:String,a:Map<*,*>) {
        require(!production)
        fun number(k:String):Long=when(val n=a[k]){is Long->n;is Int->n.toLong();else->throw Fault("invalid")}
        fun flag(k:String)=a[k] as? Boolean ?: throw Fault("invalid")
        fun text(k:String)=a[k] as? String ?: throw Fault("invalid")
        when(op){
            "getCapabilities","listAlarms","getPendingEvents" -> return
            "reconcile" -> return reconcile()
            "cancelAll" -> {for(id in listOf("A","B"))records.optJSONObject(id)?.let{action(it,"cancel")};return}
            "acknowledgeEvents" -> {
                val through=number("through")
                checkPoc(through in 0..db.optLong("seq"),"invalid")
                while(events.length()>0 && Policy.acknowledged(events.getJSONObject(0).getLong("seq"),through))events.remove(0)
                return save()
            }
            "schedule","replace","getAlarm","stop","snooze","cancel" -> Unit
            else -> throw Fault("unsupported")
        }
        val id=text("id")
        checkPoc(id=="A"||id=="B","invalid")
        val old=records.optJSONObject(id)
        if(op=="getAlarm")return checkPoc(old!=null,"missing")
        val gen=number("generation")
        if(op!="schedule")current(id,gen)
        if(op!="schedule" && op!="replace")return action(old!!,op)
        checkPoc(gen==(old?.gen?:0L),"stale")
        checkPoc(op=="replace" || old?.state !in Policy.live,"duplicate")
        val at=number("at")
        val title=text("title").trim()
        val message=text("message")
        val snooze=number("snooze")
        val timeout=number("timeout")
        checkPoc(title.length in 1..64 && message.length<=160 && snooze in 1..30 && timeout in 1..600 &&
            Policy.valid(at,now(),snooze.toInt(),timeout.toInt()),"invalid")
        val persistent=flag("persistent")
        val fallback=flag("fallback")
        checkPoc(!persistent||!fallback,"invalid")
        Policy.denial(alerts.available(persistent),exact,persistent,fallback)?.let { throw Fault(it) }
        val r=JSONObject().put("id",id).put("generation",gen+1).put("occurrence",UUID.randomUUID().toString())
            .put("at",at).put("title",title).put("message",message).put("persistent",persistent)
            .put("fallback",fallback).put("tone","system").put("vibrate",flag("vibrate"))
            .put("snooze",snooze).put("timeout",timeout).put("created",now()).put("attempts",0)
        if(old!=null && old.state in Policy.live)finish(old,"replaced")
        arm(r)
    }
}
