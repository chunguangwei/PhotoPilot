package dev.photopilot.scaffold.ui

import android.content.Context
import android.view.Gravity
import android.view.View
import android.widget.FrameLayout
import dev.photopilot.scaffold.R
import dev.photopilot.scaffold.ui.navigation.BottomNavView
import dev.photopilot.scaffold.ui.navigation.NavChrome
import dev.photopilot.scaffold.ui.navigation.RailNavView
import dev.photopilot.scaffold.ui.navigation.SidebarNavView

class MainContainerView(context: Context) : FrameLayout(context) {

    private enum class ChromeTier { BOTTOM, RAIL, SIDEBAR }

    private val contentContainer = FrameLayout(context)
    private var chromeView: View? = null
    private var chromeTier: ChromeTier? = null
    internal var bookNavigation: Pair<Int, Int>? = null
        set(value) {
            if (field == value) return
            field = value
            forceLayout()
        }
    private var installedBookNavigation: Pair<Int, Int>? = null

    var currentSection: MainSection = MainSection.FRAMES
        private set

    var sectionContent: ((MainSection) -> View?)? = null

    init {
        addView(
            contentContainer,
            LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT),
        )
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        if (contentContainer.childCount == 0) {
            showSection(currentSection)
        }
    }

    fun selectSection(section: MainSection) {
        if (section == currentSection && contentContainer.childCount > 0) {
            (chromeView as? NavChrome)?.selectSection(section)
            return
        }
        currentSection = section
        showSection(section)
        (chromeView as? NavChrome)?.selectSection(section)
    }

    private fun showSection(section: MainSection) {
        contentContainer.removeAllViews()
        val content = sectionContent?.invoke(section)
            ?: SectionPlaceholderView(context, section.titleRes)
        contentContainer.addView(
            content,
            LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT),
        )
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val widthPx = MeasureSpec.getSize(widthMeasureSpec)
        if (widthPx > 0) {
            val widthDp = widthPx / resources.displayMetrics.density
            val heightDp = MeasureSpec.getSize(heightMeasureSpec) / resources.displayMetrics.density
            val tier = when {
                bookNavigation != null -> ChromeTier.SIDEBAR
                widthDp < COMPACT_MAX_WIDTH_DP || resources.configuration.fontScale >= 1.5f -> ChromeTier.BOTTOM
                widthDp < SIDEBAR_MIN_WIDTH_DP || heightDp < 480 -> ChromeTier.RAIL
                else -> ChromeTier.SIDEBAR
            }
            if (tier != chromeTier || installedBookNavigation != bookNavigation) {
                chromeTier = tier
                installedBookNavigation = bookNavigation
                rebuildChrome(tier)
            }
        }
        if (chromeTier == ChromeTier.BOTTOM) {
            val chrome = chromeView
            if (chrome != null) {
                val layout = chrome.layoutParams as LayoutParams
                chrome.measure(
                    MeasureSpec.makeMeasureSpec((widthPx - layout.leftMargin - layout.rightMargin).coerceAtLeast(0), MeasureSpec.EXACTLY),
                    MeasureSpec.makeMeasureSpec(MeasureSpec.getSize(heightMeasureSpec), MeasureSpec.AT_MOST),
                )
                (contentContainer.layoutParams as LayoutParams).bottomMargin = chrome.measuredHeight + layout.bottomMargin
            }
        }
        super.onMeasure(widthMeasureSpec, heightMeasureSpec)
    }

    private fun rebuildChrome(tier: ChromeTier) {
        chromeView?.let { removeView(it) }
        val chrome: View
        val chromeLp: LayoutParams
        val contentLp = contentContainer.layoutParams as LayoutParams
        contentLp.bottomMargin = 0
        contentLp.leftMargin = 0
        contentLp.rightMargin = 0
        when (tier) {
            ChromeTier.BOTTOM -> {
                chrome = BottomNavView(context)
                chromeLp = LayoutParams(
                    LayoutParams.MATCH_PARENT,
                    LayoutParams.WRAP_CONTENT,
                ).apply {
                    gravity = Gravity.BOTTOM
                    marginStart = resources.getDimensionPixelSize(R.dimen.pp_space_12)
                    marginEnd = marginStart
                    bottomMargin = resources.getDimensionPixelSize(R.dimen.pp_space_8)
                }
                contentLp.marginStart = 0
                contentLp.marginEnd = 0
            }
            ChromeTier.RAIL -> {
                chrome = RailNavView(context)
                chromeLp = LayoutParams(
                    resources.getDimensionPixelSize(R.dimen.pp_rail_width),
                    LayoutParams.MATCH_PARENT,
                ).apply {
                    gravity = Gravity.START
                }
                contentLp.marginStart = chromeLp.width
                contentLp.marginEnd = 0
            }
            ChromeTier.SIDEBAR -> {
                chrome = SidebarNavView(context)
                chromeLp = LayoutParams(
                    resources.getDimensionPixelSize(R.dimen.pp_sidebar_width),
                    LayoutParams.MATCH_PARENT,
                ).apply {
                    gravity = Gravity.START
                }
                contentLp.marginStart = chromeLp.width
                contentLp.marginEnd = 0
            }
        }
        bookNavigation?.let { (leading, trailingStart) ->
            val gap = resources.getDimensionPixelSize(R.dimen.pp_space_8)
            chromeLp.gravity = Gravity.LEFT
            chromeLp.leftMargin = gap
            chromeLp.width = (leading - gap * 2).coerceAtLeast(0)
            chromeLp.topMargin = gap
            chromeLp.bottomMargin = gap
            contentLp.marginStart = trailingStart + gap
            contentLp.leftMargin = trailingStart + gap
            contentLp.rightMargin = 0
        }
        contentContainer.layoutParams = contentLp
        (chrome as NavChrome).apply {
            onSectionClick = { section -> this@MainContainerView.selectSection(section) }
            selectSection(currentSection)
        }
        addView(chrome, chromeLp)
        chromeView = chrome
        if (isLaidOut) {
            requestLayout()
        }
    }

    private companion object {
        const val COMPACT_MAX_WIDTH_DP = 600f
        const val SIDEBAR_MIN_WIDTH_DP = 840f
    }
}
