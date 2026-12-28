package com.dayora.app.alarm

import android.app.Activity
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Typeface
import android.graphics.drawable.Drawable
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.content.res.ColorStateList
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.text.SpannableString
import android.text.Spanned
import android.text.format.DateFormat
import android.text.style.ImageSpan
import android.text.style.RelativeSizeSpan
import android.view.Gravity
import android.view.View
import android.view.WindowInsets
import android.view.WindowManager
import android.widget.Button
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import java.util.Date
import kotlin.math.roundToInt

class AlarmActivity : Activity() {
    private val handler = Handler(Looper.getMainLooper())
    private val backgroundColor = Color.rgb(8, 8, 8)
    private val ink = Color.rgb(243, 244, 246)
    private val secondary = Color.rgb(173, 181, 189)
    private val accent = Color.rgb(145, 167, 255)

    private fun dp(value: Int) = (value * resources.displayMetrics.density).roundToInt()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val occurrenceIntent = intent
        val record = runCatching { Engine(this,occurrenceIntent.data?.host=="schedule").from(occurrenceIntent) }.getOrNull()
        if (record == null || !AlarmPresentation.matches(record.key, AlarmPlaybackService.active)) {
            finish()
            return
        }
        val occurrenceKey = record.key
        if (Build.VERSION.SDK_INT >= 27) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
        } else {
            @Suppress("DEPRECATION")
            window.addFlags(WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON)
        }
        window.decorView.setBackgroundColor(backgroundColor)
        window.decorView.systemUiVisibility = 0

        val font = runCatching {
            Typeface.createFromAsset(assets, "flutter_assets/assets/fonts/DMSans.ttf")
        }.getOrDefault(Typeface.DEFAULT)
        val config = resources.configuration
        val presentation = AlarmPresentation.forWindow(config.screenWidthDp, config.screenHeightDp)
        val landscape = presentation.landscape
        val compact = config.screenWidthDp <= 360 || config.screenHeightDp <= 680
        val align = if (landscape) Gravity.START else Gravity.CENTER_HORIZONTAL
        val margin = dp(if (landscape) 28 else 24)
        val gap = dp(if (compact) 16 else 24)

        fun column() = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = align
        }
        fun label(value: CharSequence, size: Float, color: Int, bold: Boolean = false) =
            TextView(this).apply {
                text = value
                textSize = size
                typeface = if (bold) Typeface.create(font, Typeface.BOLD) else font
                setTextColor(color)
                gravity = align
            }

        val wordmark = object : View(this) {
            private val mark = android.graphics.BitmapFactory.decodeResource(resources, com.dayora.app.R.drawable.dayora_v4)
            private val brush = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
            override fun onDraw(canvas: Canvas) {
                super.onDraw(canvas)
                val scale = minOf(width / 1600f, height / 441f)
                canvas.save()
                canvas.translate((width - 1600 * scale) / 2, (height - 441 * scale) / 2)
                canvas.scale(scale, scale)
                for ((left, right, tint) in listOf(Triple(0,384,accent),Triple(384,1600,ink))) {
                    val bounds = android.graphics.Rect(left,0,right,441)
                    brush.colorFilter = android.graphics.PorterDuffColorFilter(tint, android.graphics.PorterDuff.Mode.SRC_IN)
                    canvas.drawBitmap(mark,bounds,bounds,brush)
                }
                canvas.restore()
            }
        }.apply {
            contentDescription = "Dayora"
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_YES
        }

        val date = Date(record.getLong("at"))
        val renderedTime = DateFormat.getTimeFormat(this).format(date)
        val time = SpannableString(renderedTime)
        if (!DateFormat.is24HourFormat(this)) {
            val period = DateFormat.format("a", date).toString()
            val index = renderedTime.lastIndexOf(period)
            if (period.isNotBlank() && index >= 0) {
                time.setSpan(RelativeSizeSpan(.40f), index, index + period.length,
                    Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
            }
        }
        val details = column().apply {
            addView(label(time, presentation.timeSp, ink, bold = true))
            addView(label(record.getString("title"), 23f, ink, bold = true),
                LinearLayout.LayoutParams(-1, -2).apply { topMargin = dp(12) })
            val message = record.optString("message")
            if (message.isNotBlank()) {
                addView(label(message, 16f, secondary),
                    LinearLayout.LayoutParams(-1, -2).apply { topMargin = dp(8) })
            }
        }

        val actions = column().apply {
            for ((operation, caption) in listOf(
                "stop" to "Stop alarm",
                "snooze" to AlarmPresentation.snoozeLabel(record.getInt("snooze")),
            )) {
                val stop = operation == "stop"
                val tint = if (stop) backgroundColor else ink
                val icon = AlarmActionIcon(stop, if (stop) backgroundColor else accent).apply {
                    setBounds(0, 0, dp(20), dp(20))
                }
                val button = Button(this@AlarmActivity).apply {
                    text = SpannableString("  $caption").apply {
                        setSpan(ImageSpan(icon, ImageSpan.ALIGN_BASELINE), 0, 1,
                            Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                    }
                    contentDescription = caption
                    isAllCaps = false
                    typeface = Typeface.create(font, Typeface.BOLD)
                    setTextColor(tint)
                    textSize = 16f
                    minHeight = dp(60)
                    elevation = 0f
                    stateListAnimator = null
                    setPadding(dp(14), dp(12), dp(14), dp(12))
                    val shape = GradientDrawable().apply {
                        cornerRadius = dp(16).toFloat()
                        setColor(if (stop) accent else Color.rgb(21, 21, 21))
                        if (!stop) setStroke(dp(1), Color.rgb(38, 42, 50))
                    }
                    background = RippleDrawable(ColorStateList.valueOf(
                        if (stop) 0x22080808 else 0x3391a7ff), shape, null)
                    setOnClickListener {
                        if (AlarmPlaybackService.active == occurrenceKey) {
                            runCatching {
                                val engine = Engine(this@AlarmActivity,occurrenceIntent.data?.host=="schedule")
                                val current = engine.from(occurrenceIntent)
                                if (AlarmPresentation.matches(occurrenceKey, AlarmPlaybackService.active, current.key)) {
                                    engine.action(current, operation)
                                }
                            }
                            AlarmPlaybackService.release(occurrenceKey)
                        }
                        finish()
                    }
                }
                addView(button, LinearLayout.LayoutParams(-1, -2).apply {
                    if (!stop) topMargin = dp(12)
                })
            }
        }

        val body = if (landscape) {
            LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                val information = column().apply {
                    addView(wordmark, LinearLayout.LayoutParams(dp(96), dp(26)))
                    addView(details, LinearLayout.LayoutParams(-1, -2).apply { topMargin = gap })
                }
                addView(information, LinearLayout.LayoutParams(0, -2, 1.15f))
                addView(actions, LinearLayout.LayoutParams(0, -2, 1f).apply { marginStart = gap })
            }
        } else {
            column().apply {
                addView(wordmark, LinearLayout.LayoutParams(dp(96), dp(26)))
                addView(View(this@AlarmActivity), LinearLayout.LayoutParams(1, gap, 1f))
                addView(details, LinearLayout.LayoutParams(-1, -2))
                addView(View(this@AlarmActivity), LinearLayout.LayoutParams(1, gap, 1f))
                addView(actions, LinearLayout.LayoutParams(-1, -2))
            }
        }
        body.setPadding(margin, gap, margin, gap)
        val scroll = ScrollView(this).apply {
            isFillViewport = true
            setBackgroundColor(backgroundColor)
            addView(body, FrameLayout.LayoutParams(-1, -2))
            // Under enforced edge-to-edge, keep content and controls inside system bars and cutouts.
            if (Build.VERSION.SDK_INT >= 30) {
                setOnApplyWindowInsetsListener { view, insets ->
                    val safe = insets.getInsets(WindowInsets.Type.systemBars() or
                        WindowInsets.Type.displayCutout())
                    view.setPadding(safe.left, safe.top, safe.right, safe.bottom)
                    WindowInsets.CONSUMED
                }
            }
        }
        setContentView(scroll)

        handler.post(object : Runnable {
            override fun run() {
                if (AlarmPlaybackService.active != occurrenceKey) finish()
                else handler.postDelayed(this, 500)
            }
        })
    }

    override fun onDestroy() {
        handler.removeCallbacksAndMessages(null)
        super.onDestroy()
    }
}

private class AlarmActionIcon(private val stop: Boolean, color: Int) : Drawable() {
    private val brush = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        this.color = color
        style = Paint.Style.STROKE
        strokeWidth = 1.7f
        strokeCap = Paint.Cap.ROUND
    }

    override fun draw(canvas: Canvas) {
        canvas.save()
        canvas.translate(bounds.left.toFloat(), bounds.top.toFloat())
        canvas.scale(bounds.width() / 24f, bounds.height() / 24f)
        canvas.drawCircle(12f, 13f, 7f, brush)
        canvas.drawLine(4f, 7f, 8f, 3f, brush)
        canvas.drawLine(16f, 3f, 20f, 7f, brush)
        if (stop) canvas.drawLine(4f, 4f, 20f, 20f, brush)
        else {
            canvas.drawLine(12f, 9f, 12f, 13f, brush)
            canvas.drawLine(12f, 13f, 15f, 15f, brush)
        }
        canvas.restore()
    }

    override fun setAlpha(alpha: Int) { brush.alpha = alpha }
    override fun setColorFilter(filter: android.graphics.ColorFilter?) { brush.colorFilter = filter }
    @Deprecated("Deprecated in Android")
    override fun getOpacity() = android.graphics.PixelFormat.TRANSLUCENT
}
