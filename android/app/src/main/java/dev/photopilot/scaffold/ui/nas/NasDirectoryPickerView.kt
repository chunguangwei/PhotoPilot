package dev.photopilot.scaffold.ui.nas

import android.content.Context
import android.graphics.drawable.GradientDrawable
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.widget.CheckBox
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import dev.photopilot.scaffold.R
import dev.photopilot.scaffold.ui.widget.primaryButton
import dev.photopilot.scaffold.ui.widget.screenHeader

class NasDirectoryPickerView(context: Context) : LinearLayout(context) {

    var onBack: (() -> Unit)? = null
    var onLoadDirectory: ((String, (List<String>?) -> Unit) -> Unit)? = null
    var onConfirm: ((Set<String>, Boolean) -> Unit)? = null
    var rootPath: String = ""

    private val selected = mutableSetOf<String>()
    private var recursive = true
    private var currentDir = ""
    private val pathLine: TextView
    private val parentRow: TextView
    private val listColumn: LinearLayout
    private val countLine: TextView
    private val confirmButton: View
    private val submitStatus: TextView
    private var submitting = false
    private val recursiveToggle: CheckBox

    init {
        orientation = VERTICAL
        setBackgroundColor(context.getColor(R.color.pp_surface_canvas))
        isClickable = true
        val res = resources
        val inset = res.getDimensionPixelSize(R.dimen.pp_content_inset)

        val content = LinearLayout(context).apply { orientation = VERTICAL }
        val scroll = ScrollView(context).apply {
            isFillViewport = true
            addView(content, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        }
        addView(scroll, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        val fixedTop = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(inset, res.getDimensionPixelSize(R.dimen.pp_space_8), inset, 0)
        }
        val headerRow = screenHeader(context, R.string.source_nas_choose_folders) { onBack?.invoke() }
        fixedTop.addView(headerRow, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        pathLine = TextView(context).apply {
            setTextSize(TypedValue.COMPLEX_UNIT_PX, res.getDimension(R.dimen.pp_text_meta))
            setTextColor(context.getColor(R.color.pp_text_secondary))
        }
        fixedTop.addView(
            pathLine,
            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                topMargin = res.getDimensionPixelSize(R.dimen.pp_space_8)
            },
        )
        parentRow = TextView(context).apply {
            text = res.getString(R.string.common_back)
            contentDescription = text
            setTextSize(TypedValue.COMPLEX_UNIT_PX, res.getDimension(R.dimen.pp_text_body))
            setTextColor(context.getColor(R.color.pp_accent_action))
            minimumHeight = res.getDimensionPixelSize(R.dimen.pp_touch_target)
            gravity = Gravity.CENTER_VERTICAL
            isClickable = true
            isFocusable = true
            setOnClickListener { ascend() }
        }
        fixedTop.addView(parentRow, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        content.addView(fixedTop, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))

        listColumn = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(inset, res.getDimensionPixelSize(R.dimen.pp_space_8), inset, 0)
        }
        content.addView(listColumn, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))

        val bottomBar = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(context.getColor(R.color.pp_surface_panel))
            val pad = res.getDimensionPixelSize(R.dimen.pp_space_16)
            setPadding(pad, res.getDimensionPixelSize(R.dimen.pp_space_12), pad, res.getDimensionPixelSize(R.dimen.pp_space_16))
            background = GradientDrawable().apply {
                setColor(context.getColor(R.color.pp_surface_panel))
                cornerRadius = res.getDimension(R.dimen.pp_radius_group)
            }
        }
        countLine = TextView(context).apply {
            setTextSize(TypedValue.COMPLEX_UNIT_PX, res.getDimension(R.dimen.pp_text_body))
            setTextColor(context.getColor(R.color.pp_text_primary))
        }
        submitStatus = TextView(context).apply {
            setTextColor(context.getColor(R.color.pp_text_secondary))
            visibility = GONE
        }
        bottomBar.addView(submitStatus, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        confirmButton = primaryButton(context, R.string.common_save).apply {
            setOnClickListener { if (!submitting && selected.isNotEmpty()) onConfirm?.invoke(selected.toSet(), recursive) }
        }
        bottomBar.addView(countLine, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        recursiveToggle = CheckBox(context).apply {
            text = res.getString(R.string.rule_recursive_toggle)
            contentDescription = text
            isChecked = true
            setTextSize(TypedValue.COMPLEX_UNIT_PX, res.getDimension(R.dimen.pp_text_body))
            setTextColor(context.getColor(R.color.pp_text_primary))
            minimumHeight = res.getDimensionPixelSize(R.dimen.pp_touch_target)
            setOnCheckedChangeListener { _, checked -> recursive = checked }
        }
        bottomBar.addView(
            recursiveToggle,
            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                topMargin = res.getDimensionPixelSize(R.dimen.pp_space_8)
            },
        )
        bottomBar.addView(
            confirmButton,
            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                topMargin = res.getDimensionPixelSize(R.dimen.pp_space_8)
            },
        )
        content.addView(
            bottomBar,
            LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                marginStart = inset
                marginEnd = inset
                bottomMargin = inset
            },
        )
        refreshCount()
    }

    fun preselect(directories: Set<String>, recursive: Boolean) {
        selected.clear()
        selected.addAll(directories)
        this.recursive = recursive
        recursiveToggle.isChecked = recursive
        refreshCount()
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        if (listColumn.childCount == 0) {
            load(rootPath)
        }
    }

    private fun load(dir: String) {
        currentDir = dir
        pathLine.text = if (dir.isEmpty()) "/" else "/$dir"
        val atRoot = dir == rootPath
        parentRow.isEnabled = !atRoot
        parentRow.alpha = if (atRoot) DISABLED_ALPHA else 1f
        renderMessage(resources.getString(R.string.common_loading))
        onLoadDirectory?.invoke(dir) { children ->
            if (dir != currentDir) return@invoke
            when {
                children == null -> renderMessage(resources.getString(R.string.source_nas_picker_error))
                else -> renderChildren(children)
            }
        }
    }

    private fun renderMessage(text: String) {
        val res = resources
        listColumn.removeAllViews()
        val message = TextView(context).apply {
            this.text = text
            setTextSize(TypedValue.COMPLEX_UNIT_PX, res.getDimension(R.dimen.pp_text_body))
            setTextColor(context.getColor(R.color.pp_text_secondary))
            minimumHeight = res.getDimensionPixelSize(R.dimen.pp_touch_target)
            gravity = Gravity.CENTER_VERTICAL
        }
        listColumn.addView(message, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
    }

    private fun renderChildren(children: List<String>) {
        val res = resources
        listColumn.removeAllViews()
        val wholeRow = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            minimumHeight = res.getDimensionPixelSize(R.dimen.pp_touch_target)
            isClickable = true
            isFocusable = true
        }
        val wholeToggle = CheckBox(context).apply {
            isChecked = selected.contains(currentDir)
            minimumHeight = res.getDimensionPixelSize(R.dimen.pp_touch_target)
            contentDescription = res.getString(R.string.source_nas_picker_whole)
            setOnCheckedChangeListener { _, checked ->
                if (checked) {
                    selected.add(currentDir)
                    recursive = true
                    recursiveToggle.isChecked = true
                } else {
                    selected.remove(currentDir)
                }
                refreshCount()
            }
        }
        val wholeLabel = TextView(context).apply {
            text = res.getString(R.string.source_nas_picker_whole)
            setTextSize(TypedValue.COMPLEX_UNIT_PX, res.getDimension(R.dimen.pp_text_body))
            setTextColor(context.getColor(R.color.pp_text_primary))
            gravity = Gravity.CENTER_VERTICAL
            minimumHeight = res.getDimensionPixelSize(R.dimen.pp_touch_target)
        }
        wholeRow.addView(wholeToggle, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
        wholeRow.addView(wholeLabel, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
        wholeRow.setOnClickListener { wholeToggle.toggle() }
        listColumn.addView(wholeRow, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        if (children.isEmpty()) {
            listColumn.addView(
                TextView(context).apply {
                    text = res.getString(R.string.source_nas_picker_empty)
                    setTextSize(TypedValue.COMPLEX_UNIT_PX, res.getDimension(R.dimen.pp_text_meta))
                    setTextColor(context.getColor(R.color.pp_text_secondary))
                    minimumHeight = res.getDimensionPixelSize(R.dimen.pp_touch_target)
                    gravity = Gravity.CENTER_VERTICAL
                },
                LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT),
            )
        }
        children.forEach { child ->
            val full = if (currentDir.isEmpty()) child else "$currentDir/$child"
            val row = LinearLayout(context).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                minimumHeight = res.getDimensionPixelSize(R.dimen.pp_touch_target)
                isClickable = true
                isFocusable = true
                setOnClickListener { load(full) }
            }
            val toggle = CheckBox(context).apply {
                isChecked = selected.contains(full)
                minimumHeight = res.getDimensionPixelSize(R.dimen.pp_touch_target)
                contentDescription = child
                setOnCheckedChangeListener { _, checked ->
                    if (checked) selected.add(full) else selected.remove(full)
                    refreshCount()
                }
            }
            val name = TextView(context).apply {
                text = child
                setTextSize(TypedValue.COMPLEX_UNIT_PX, res.getDimension(R.dimen.pp_text_body))
                setTextColor(context.getColor(R.color.pp_text_primary))
                gravity = Gravity.CENTER_VERTICAL
                minimumHeight = res.getDimensionPixelSize(R.dimen.pp_touch_target)
            }
            val chevron = TextView(context).apply {
                text = "›"
                setTextSize(TypedValue.COMPLEX_UNIT_PX, res.getDimension(R.dimen.pp_text_body))
                setTextColor(context.getColor(R.color.pp_text_secondary))
                gravity = Gravity.CENTER
                minimumHeight = res.getDimensionPixelSize(R.dimen.pp_touch_target)
                minimumWidth = res.getDimensionPixelSize(R.dimen.pp_touch_target)
                importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
            }
            row.addView(toggle, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
            row.addView(name, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
            row.addView(chevron, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
            listColumn.addView(row, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        }
    }

    private fun ascend() {
        if (currentDir == rootPath) return
        load(currentDir.substringBeforeLast('/', ""))
    }

    fun setSubmissionState(active: Boolean, failed: Boolean = false) {
        submitting = active
        val chinese = resources.configuration.locales[0].language == "zh"
        submitStatus.text = when {
            active -> if (chinese) "正在保存来源并索引照片…" else "Saving source and indexing photos…"
            failed -> if (chinese) "未能完成来源配置。请检查连接，再点「保存」重试。" else "Couldn’t finish adding this source. Check the connection and tap Save to retry."
            else -> ""
        }
        submitStatus.visibility = if (active || failed) VISIBLE else GONE
        recursiveToggle.isEnabled = !active
        refreshCount()
    }

    override fun dispatchTouchEvent(event: android.view.MotionEvent): Boolean =
        if (submitting) true else super.dispatchTouchEvent(event)

    private fun refreshCount() {
        val res = resources
        val count = selected.size
        countLine.text = if (count == 0) {
            if (res.configuration.locales[0].language == "zh") "未选择目录" else "No folders selected"
        } else res.getQuantityString(R.plurals.sources_folders_count, count, count)
        confirmButton.isEnabled = count > 0 && !submitting
        confirmButton.alpha = if (confirmButton.isEnabled) 1f else DISABLED_ALPHA
    }

    private companion object {
        const val DISABLED_ALPHA = 0.5f
    }
}
