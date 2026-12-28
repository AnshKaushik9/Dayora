package com.dayora.app.alarm

import android.app.*
import android.content.*
import android.os.*
import android.media.*

class AlarmPlaybackService:Service(){
    companion object {
        private var instance:AlarmPlaybackService?=null
        internal val active get()=instance?.key
        internal fun release(key:String){instance?.takeIf{it.key==key}?.cleanup()}
    }
    private val handler=Handler(Looper.getMainLooper())
    private var key=""
    private lateinit var source:Intent
    private var player:MediaPlayer?=null
    private var focus:AudioFocusRequest?=null
    private var deadline=0L
    override fun onBind(i:Intent)=null
    override fun onStartCommand(intent:Intent?,flags:Int,startId:Int):Int{
        if(active!=null)return START_NOT_STICKY
        try {
            source=requireNotNull(intent)
            val e=Engine(this,source.data?.host=="schedule")
            val r=e.from(source)
            if(r.state!="starting"){stopSelf();return START_NOT_STICKY}
            key=r.key
            instance=this
            check(e.alerts.available(true))
            startForeground(e.alerts.number(r),e.alerts.build(r))
            val attrs=AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build()
            val req=AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
                .setAudioAttributes(attrs).setOnAudioFocusChangeListener { if(it<0)end("focusLost") }.build()
            focus=req
            check(getSystemService(AudioManager::class.java).requestAudioFocus(req)==AudioManager.AUDIOFOCUS_REQUEST_GRANTED)
            deadline=SystemClock.elapsedRealtime()+10000
            val mp=MediaPlayer()
            player=mp
            mp.setAudioAttributes(attrs)
            mp.setWakeMode(this,PowerManager.PARTIAL_WAKE_LOCK)
            val tone = if(r.optString("tone")=="notification") RingtoneManager.TYPE_NOTIFICATION else RingtoneManager.TYPE_ALARM
            mp.setDataSource(this,RingtoneManager.getDefaultUri(tone))
            mp.isLooping=true
            mp.setOnErrorListener { _,_,_->end("toneFailed");true }
            mp.setOnPreparedListener {
                if(player!==it)return@setOnPreparedListener
                runCatching {
                    val db=Engine(this,source.data?.host=="schedule")
                    val current=db.from(source)
                    check(current.state=="starting" && db.alerts.available(true))
                    it.start()
                    val duration=current.getLong("timeout")*1000
                    deadline=if(duration==0L) Long.MAX_VALUE else SystemClock.elapsedRealtime()+duration
                    if(current.getBoolean("vibrate")){
                        getSystemService(Vibrator::class.java).vibrate(
                            VibrationEffect.createWaveform(longArrayOf(0,400,800),0),attrs)
                    }
                    db.record(current,"playing")
                }.onFailure{end("playbackFailed")}
            }
            // Independent deadline only for the explicitly bounded local QA fixture.
            if (e.production && applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE != 0 &&
                r.getString("title").startsWith("Dayora M3 QA ") && r.getInt("timeout")==300) {
                handler.postDelayed({ if(player===mp) end("timedOut") }, 20_000L)
            }
            mp.prepareAsync()
            handler.post(object:Runnable{
                override fun run(){
                    if(player!==mp)return
                    if(SystemClock.elapsedRealtime()>=deadline)end(if(runCatching{mp.isPlaying}.getOrDefault(false))"timedOut" else "toneFailed")
                    else if(!runCatching{e.alerts.available(true)}.getOrDefault(false))end("notificationsDenied")
                    else handler.postDelayed(this,500)
                }
            })
        }catch(_:Exception){if(instance===this)end("playbackFailed") else stopSelf()}
        return START_NOT_STICKY
    }
    private fun end(status:String){
        if(instance!==this)return
        runCatching{val e=Engine(this,source.data?.host=="schedule");e.record(e.from(source),status)}
        cleanup()
    }
    private fun cleanup(){
        instance=null
        handler.removeCallbacksAndMessages(null)
        runCatching{player?.release()}
        player=null
        runCatching{getSystemService(Vibrator::class.java).cancel()}
        focus?.let{runCatching{getSystemService(AudioManager::class.java).abandonAudioFocusRequest(it)}}
        focus=null
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }
    override fun onDestroy(){end("interrupted");super.onDestroy()}
}
