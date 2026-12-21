package dev.photopilot.scaffold.ui

import android.app.Activity
import android.content.Context
import android.graphics.Rect
import androidx.window.layout.FoldingFeature
import androidx.window.layout.WindowInfoTracker
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.flow.collect
import android.view.View
import android.widget.FrameLayout
import dev.photopilot.scaffold.R
import dev.photopilot.scaffold.ui.player.PlayerView

class AppRootView(context: Context) : FrameLayout(context) {

    private var foldJob: Job? = null
    private var separatingFold: FoldingFeature? = null

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        val activity = context as? Activity ?: return
        foldJob = CoroutineScope(Dispatchers.Main.immediate).launch {
            WindowInfoTracker.getOrCreate(activity).windowLayoutInfo(activity).collect { info ->
                separatingFold = info.displayFeatures.filterIsInstance<FoldingFeature>().firstOrNull { it.isSeparating }
                requestLayout()
            }
        }
    }

    override fun onDetachedFromWindow() {
        foldJob?.cancel()
        foldJob = null
        super.onDetachedFromWindow()
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val width = MeasureSpec.getSize(widthMeasureSpec)
        val height = MeasureSpec.getSize(heightMeasureSpec)
        val available = Rect(paddingLeft, paddingTop, width - paddingRight, height - paddingBottom)
        val pane = Rect(available)
        var bookNavigation: Pair<Int, Int>? = null
        var continuousVerticalFold = false
        separatingFold?.let { fold ->
            val location = IntArray(2)
            getLocationInWindow(location)
            val hinge = Rect(fold.bounds).apply { offset(-location[0], -location[1]) }
            if (fold.orientation == FoldingFeature.Orientation.VERTICAL && hinge.left > available.left && hinge.right < available.right) {
                continuousVerticalFold = fold.occlusionType == FoldingFeature.OcclusionType.NONE
                val leading = hinge.left - available.left
                val trailing = available.right - hinge.right
                val minimum = (280 * resources.displayMetrics.density).toInt()
                if (baseView is MainContainerView && overlays.isEmpty() && leading >= minimum && trailing >= minimum) {
                    bookNavigation = leading to (hinge.right - available.left)
                } else if (leading >= trailing) pane.right = hinge.left
                else pane.left = hinge.right
            } else if (fold.orientation == FoldingFeature.Orientation.HORIZONTAL && hinge.top > available.top && hinge.bottom < available.bottom) {
                if (hinge.top - available.top >= available.bottom - hinge.bottom) pane.bottom = hinge.top
                else pane.top = hinge.bottom
            }
        }
        (baseView as? MainContainerView)?.bookNavigation = bookNavigation
        for (child in listOfNotNull(baseView) + overlays) {
            val params = child.layoutParams as LayoutParams
            val player = child as? PlayerView
            val childPane = if (player != null && continuousVerticalFold) available else pane
            player?.setFoldSafePane(if (continuousVerticalFold) Rect(pane).apply { offset(-available.left, -available.top) } else null)
            params.leftMargin = childPane.left - available.left
            params.rightMargin = available.right - childPane.right
            params.topMargin = childPane.top - available.top
            params.bottomMargin = available.bottom - childPane.bottom
        }
        super.onMeasure(widthMeasureSpec, heightMeasureSpec)
    }

    var baseView: View? = null
        private set

    init {
        setBackgroundColor(context.getColor(R.color.pp_surface_canvas))
    }

    var fullBleedOverlay: Boolean = false
        set(value) {
            if (field == value) return
            field = value
            setBackgroundColor(context.getColor(if (value) R.color.pp_surface_rest else R.color.pp_surface_canvas))
            requestApplyInsets()
        }

    private val overlays = ArrayDeque<View>()

    fun setBase(view: View) {
        overlays.forEach { removeView(it) }
        overlays.clear()
        baseView?.let { removeView(it) }
        baseView = view
        addView(
            view,
            0,
            LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT),
        )
    }

    fun pushOverlay(view: View) {
        overlays.addLast(view)
        addView(
            view,
            LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT),
        )
    }

    fun popOverlay(): View? {
        val view = overlays.removeLastOrNull() ?: return null
        removeView(view)
        return view
    }

    fun removeOverlay(view: View): Boolean {
        if (!overlays.remove(view)) return false
        removeView(view)
        return true
    }

    fun topOverlay(): View? = overlays.lastOrNull()

    fun addFloat(view: View, params: LayoutParams) {
        addView(view, params)
    }

    fun removeFloat(view: View) {
        removeView(view)
    }
}
