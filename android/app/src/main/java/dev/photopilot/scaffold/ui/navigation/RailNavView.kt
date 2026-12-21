package dev.photopilot.scaffold.ui.navigation

import android.content.Context
import android.view.Gravity
import android.widget.LinearLayout
import android.widget.ScrollView
import dev.photopilot.scaffold.R
import dev.photopilot.scaffold.ui.widget.glassSurface
import dev.photopilot.scaffold.ui.MainSection

internal class RailNavView(context: Context) : LinearLayout(context), NavChrome {

    override var onSectionClick: (MainSection) -> Unit = {}

    private val items: List<NavItemView>

    init {
        orientation = VERTICAL
        background = glassSurface(context)
        val column = LinearLayout(context).apply {
            orientation = VERTICAL
            gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
        }
        val space8 = resources.getDimensionPixelSize(R.dimen.pp_space_8)
        items = MainSection.entries.map { section ->
            NavItemView(context, section, NavItemView.Style.RAIL).apply {
                onClick = { onSectionClick(it) }
                column.addView(
                    this,
                    LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                        topMargin = space8
                        bottomMargin = space8
                    },
                )
            }
        }
        val scroll = ScrollView(context).apply {
            isVerticalScrollBarEnabled = false
            addView(column, android.widget.FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        }
        addView(scroll, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
    }

    override fun selectSection(section: MainSection) {
        items.forEach { it.isSelected = it.section == section }
    }
}
