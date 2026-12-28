package com.dayora.app.alarm

import android.app.*
import android.content.*
import android.os.*
import android.net.Uri
import org.json.JSONObject
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

class AlarmBridge(private val activity:Activity,messenger:BinaryMessenger){
    private val channel=MethodChannel(messenger,"com.dayora.app/alarms")
    fun dispose()=channel.setMethodCallHandler(null)
    fun resume(){runCatching{Engine(activity).reconcile()}}
    init {
        channel.setMethodCallHandler { call,result ->
            val args=call.arguments as? Map<*,*>
            val response=mutableMapOf<String,Any?>("ok" to false,"id" to args?.get("id"),"version" to 1)
            try {
                checkPoc(args?.get("version")==1,"version")
                val engine=Engine(activity)
                val pkg=Uri.parse("package:"+activity.packageName)
                when(call.method){
                    "notifications" -> if(Build.VERSION.SDK_INT>=33 &&
                        activity.checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS)!=0)
                        activity.requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS),160)
                    else activity.startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                        .putExtra(Settings.EXTRA_APP_PACKAGE,activity.packageName))
                    "exactAccess" -> if(Build.VERSION.SDK_INT>=31)
                        activity.startActivity(Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM,pkg))
                    "screenAccess" -> if(Build.VERSION.SDK_INT>=34)
                        activity.startActivity(Intent(Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT,pkg))
                    else -> engine.call(call.method,args!!)
                }
                response["data"]=engine.snapshot()
                response["ok"]=true
                response["code"]="ok"
            }catch(e:Exception){
                response["code"]=when(e){
                    is Fault -> e.code
                    is ActivityNotFoundException -> "unavailable"
                    is SecurityException -> "permission"
                    else -> "storage"
                }
            }
            result.success(response)
        }
    }
}
