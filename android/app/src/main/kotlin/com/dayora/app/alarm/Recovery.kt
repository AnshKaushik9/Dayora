package com.dayora.app.alarm

import android.app.*
import android.content.*
import android.os.*
import android.net.Uri
import org.json.JSONObject

class Recovery:BroadcastReceiver(){
    override fun onReceive(context:Context,intent:Intent){
        if(intent.action in setOf(Intent.ACTION_BOOT_COMPLETED,Intent.ACTION_TIME_CHANGED,
            Intent.ACTION_TIMEZONE_CHANGED,Intent.ACTION_MY_PACKAGE_REPLACED,
            AlarmManager.ACTION_SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED)){
            runCatching{Engine(context,true).reconcile()}
            if (context.applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE != 0)
                runCatching{Engine(context).reconcile()}
        }
    }
}
