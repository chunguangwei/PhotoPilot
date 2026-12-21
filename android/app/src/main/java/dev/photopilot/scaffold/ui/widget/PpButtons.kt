package dev.photopilot.scaffold.ui.widget

import android.content.Context
import android.content.res.ColorStateList
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.StateListDrawable
import android.util.TypedValue
import android.view.Gravity
import android.widget.TextView
import dev.photopilot.scaffold.R

internal fun primaryButton(context: Context, textRes: Int): TextView =
    TextView(context).apply {
        val res = resources
        text = res.getString(textRes)
        setTextSize(TypedValue.COMPLEX_UNIT_PX, res.getDimension(R.dimen.pp_text_body))
        setTextColor(ColorStateList(
            arrayOf(intArrayOf(-android.R.attr.state_enabled), intArrayOf()),
            intArrayOf(context.getColor(R.color.pp_text_secondary), context.getColor(R.color.pp_surface_canvas)),
        ))
        gravity = Gravity.CENTER
        minimumHeight = res.getDimensionPixelSize(R.dimen.pp_touch_target)
        val horizontal = res.getDimensionPixelSize(R.dimen.pp_space_24)
        setPadding(horizontal, 0, horizontal, 0)
        fun shape(color: Int, outlined: Boolean = false) = GradientDrawable().apply {
            setColor(context.getColor(color))
            cornerRadius = res.getDimension(R.dimen.pp_radius_group)
            if (outlined) setStroke((res.displayMetrics.density * 2).toInt(), context.getColor(R.color.pp_text_secondary))
        }
        background = StateListDrawable().apply {
            addState(intArrayOf(-android.R.attr.state_enabled), shape(R.color.pp_surface_panel, outlined = true))
            addState(intArrayOf(android.R.attr.state_pressed), shape(R.color.pp_text_secondary))
            addState(intArrayOf(android.R.attr.state_focused), shape(R.color.pp_text_primary, outlined = true))
            addState(intArrayOf(), shape(R.color.pp_text_primary))
        }
        isClickable = true
        isFocusable = true
    }

internal fun secondaryButton(context: Context, textRes: Int): TextView =
    TextView(context).apply {
        val res = resources
        text = res.getString(textRes)
        setTextSize(TypedValue.COMPLEX_UNIT_PX, res.getDimension(R.dimen.pp_text_body))
        setTextColor(context.getColor(R.color.pp_accent_action))
        gravity = Gravity.CENTER
        minimumHeight = res.getDimensionPixelSize(R.dimen.pp_touch_target)
        val horizontal = res.getDimensionPixelSize(R.dimen.pp_space_24)
        setPadding(horizontal, 0, horizontal, 0)
        isClickable = true
        isFocusable = true
        val feedback = TypedValue()
        if (context.theme.resolveAttribute(android.R.attr.selectableItemBackground, feedback, true)) {
            setBackgroundResource(feedback.resourceId)
        }
    }

internal fun glassSurface(context: Context, onPhoto: Boolean = false): GradientDrawable {
    val resources = context.resources
    val base = context.getColor(if (onPhoto) R.color.pp_surface_photo_control else R.color.pp_surface_panel)
    val dark = resources.configuration.uiMode and android.content.res.Configuration.UI_MODE_NIGHT_MASK == android.content.res.Configuration.UI_MODE_NIGHT_YES
    val highlight = if (onPhoto || dark) Color.argb(30, 255, 255, 255) else Color.argb(100, 255, 255, 255)
    fun blend(foreground: Int, background: Int): Int {
        val alpha = Color.alpha(foreground) / 255f
        fun mix(a: Int, b: Int) = (a * alpha + b * (1 - alpha)).toInt()
        return Color.rgb(mix(Color.red(foreground), Color.red(background)), mix(Color.green(foreground), Color.green(background)), mix(Color.blue(foreground), Color.blue(background)))
    }
    val power = context.getSystemService(android.os.PowerManager::class.java)
    val opacity = if (onPhoto && android.os.Build.VERSION.SDK_INT >= 31 && power?.isPowerSaveMode != true) 232 else 255
    fun surface(color: Int) = (color and 0x00ffffff) or (opacity shl 24)
    return GradientDrawable(GradientDrawable.Orientation.TL_BR, intArrayOf(surface(blend(highlight, base)), surface(base))).apply {
        cornerRadius = resources.getDimension(R.dimen.pp_radius_modal)
        setStroke(resources.displayMetrics.density.toInt().coerceAtLeast(1), if (onPhoto || dark) Color.argb(65, 255, 255, 255) else context.getColor(R.color.pp_separator))
    }
}
