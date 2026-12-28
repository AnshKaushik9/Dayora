package com.dayora.app.alarm

import android.app.*
import android.content.*
import android.os.*
import android.net.Uri
import org.json.JSONObject

internal class Alerts(val c:Context, val production:Boolean=false){
    private val host = if (production) "schedule" else "test"
    private val nm=c.getSystemService(NotificationManager::class.java)
    private fun channel(p:Boolean)=if(p)"$host.audio" else "$host.standard"
    init {
        nm.createNotificationChannel(NotificationChannel(channel(false),if(production)"Reminders" else "Standard tests",3))
        nm.createNotificationChannel(NotificationChannel(channel(true),if(production)"Alarms" else "Persistent tests",4).apply{
            setSound(null,null);enableVibration(false)
        })
    }
    val full get()=Build.VERSION.SDK_INT<34 || nm.canUseFullScreenIntent()
    fun available(p:Boolean)=nm.areNotificationsEnabled() &&
        (nm.getNotificationChannel(channel(p))?.importance?:0)>0
    fun number(r:JSONObject)=if(production) r.getInt("notification") else if(r.id=="A")1601 else 1602
    fun remove(r:JSONObject)=nm.cancel(number(r))
    fun build(r:JSONObject):Notification{
        fun action(name:String)=PendingIntent.getBroadcast(c,0,
            Intent(c,AlarmActionReceiver::class.java).setAction(name)
                .setData(Uri.parse("dayora://$host/${r.key}")),PendingIntent.FLAG_IMMUTABLE)
        val b=Notification.Builder(c,channel(r.persistent)).setSmallIcon(android.R.drawable.ic_lock_idle_alarm)
            .setContentTitle((if(production) "" else "Dayora test · ")+r.getString("title")).setContentText(r.getString("message"))
            .setWhen(r.getLong("at")).setShowWhen(true).setVisibility(Notification.VISIBILITY_PRIVATE)
        if(production && !r.persistent) {
            val open = Intent(c,ReminderOpenActivity::class.java)
                .setData(Uri.parse("dayora://schedule/${r.key}"))
            b.setContentIntent(PendingIntent.getActivity(c,0,open,PendingIntent.FLAG_IMMUTABLE))
            b.addAction(Notification.Action.Builder(null,"Complete",action("complete")).build())
        } else b.addAction(Notification.Action.Builder(null,"Snooze",action("snooze")).build())
            .addAction(Notification.Action.Builder(null,"Stop",action("stop")).build())
        if(r.persistent){
            val view=PendingIntent.getActivity(c,0,Intent(c,AlarmActivity::class.java)
                .setData(Uri.parse("dayora://$host/${r.key}")),PendingIntent.FLAG_IMMUTABLE)
            b.setCategory(Notification.CATEGORY_ALARM).setOngoing(true).setContentIntent(view)
            if(full)b.setFullScreenIntent(view,true)
        }else b.setDeleteIntent(action("dismiss"))
        return b.build()
    }
    fun post(r:JSONObject)=nm.notify(number(r),build(r))
}

internal fun Engine.from(i:Intent):JSONObject {
    val parts=i.data?.pathSegments ?: throw Fault("invalid")
    checkPoc(i.data?.host==host && parts.size==2,"invalid")
    return current(parts[0],parts[1].toLong())
}

class AlarmReceiver:BroadcastReceiver(){
    override fun onReceive(c:Context,i:Intent){
        if(i.action!="fire")return
        runCatching {
            val e=Engine(c,i.data?.host=="schedule")
            val r=e.from(i)
            if(!Policy.accepts(r.gen,i.data!!.lastPathSegment!!.toLong(),r.state)||now()<r.getLong("at"))return
            if(e.production && now()-r.getLong("at")>60000) return e.finish(r,"missed")
            if(e.production) e.schedule(r.getJSONObject("definition"),now())
            r.put("trigger",now()).put("attempts",r.optInt("attempts")+1)
            if(!e.alerts.available(r.persistent))return e.record(r,"notificationsDenied")
            if(!r.persistent){
                e.record(r,"posting")
                try { e.alerts.post(r) } catch(_:Exception){return e.record(r,"postFailed")}
                e.record(r,"posted")
            }else{
                if(AlarmPlaybackService.active!=null || Policy.playbackBusy(e.records.keys().asSequence().toList().map{e.records.optJSONObject(it)?.state}))
                    return e.record(r,"busy")
                e.record(r,"starting")
                try {
                    checkNotNull(c.startForegroundService(Intent(c,AlarmPlaybackService::class.java).setData(i.data)))
                }catch(_:Exception){e.record(r,"serviceDenied")}
            }
        }
    }
}
class AlarmActionReceiver:BroadcastReceiver(){
    override fun onReceive(c:Context,i:Intent){
        if(i.action !in setOf("snooze","stop","dismiss","complete"))return
        runCatching {val e=Engine(c,i.data?.host=="schedule");e.action(e.from(i),i.action!!)}
            .onFailure{AlarmPlaybackService.release(i.data?.path?.drop(1).orEmpty())}
    }
}

class ReminderOpenActivity:Activity() {
    override fun onCreate(state:Bundle?) {
        super.onCreate(state)
        runCatching {
            val engine=Engine(this,true)
            val row=engine.from(intent)
            require(!row.persistent && row.state=="posted")
            engine.db.put("open",row.id)
            // Opening it is reading it: the notification goes, the reminder stays unfinished.
            engine.finish(row,"dismissed")
            startActivity(Intent(this,com.dayora.app.MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP))
        }
        finish()
    }
}
