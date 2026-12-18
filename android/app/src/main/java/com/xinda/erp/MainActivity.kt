package com.xinda.erp

import android.annotation.SuppressLint
import android.app.Activity
import android.app.AlertDialog
import android.content.Context
import android.graphics.Color
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.text.InputType
import android.view.Gravity
import android.view.KeyEvent
import android.view.View
import android.view.ViewGroup
import android.webkit.JsPromptResult
import android.webkit.JsResult
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.ArrayAdapter
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast

/**
 * 信达 ERP Android：纯 ERP 单系统壳（2026-12-18 精简版）。
 * 与旧版相比：
 *  - 移除「切换」按钮与整套 ERP⇄网站 双系统逻辑（不加载网站、不记忆网站地址、无切换密码）
 *  - 移除网页宫格里的「同步」「切换」两个入口（WebView 注入 CSS 隐藏，服务端零改动）
 *  - 保留：冷启动固定 ECS 版、ERP 各服务器槽位地址记忆、刷新/设置、-999 等价过滤、
 *          JS 对话框、target=_blank 本窗打开、返回键回退
 */
class MainActivity : Activity() {

    companion object {
        private const val PREF = "xinda_erp_prefs"
        private const val LEGACY_URL_KEY = "xinda_erp_server_url"
        private const val ACTIVE_SLOT_KEY = "xinda_erp_active_slot"
        private const val CUSTOM_URL_KEY = "xinda_erp_url_custom"

        // Android 的 ERROR_ABORTED(-1) 等价 iOS -999：导航被新请求取消，属正常现象
        private const val ERROR_ABORTED = -1

        // 保留 XindaMobileApp 标记：服务端据此渲染移动版界面（只隐藏宫格入口，不改界面本身）
        private const val ERP_UA =
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 " +
            "(KHTML, like Gecko) Version/17.0 Safari/605.1.15 XindaMobileApp/1.0"

        // 隐藏网页宫格里的「同步」(/page/hqbsync) 与「切换」(m-tile-switch / xinda://site)
        private val HIDE_TILES_JS = """
            (function(){
              try{
                var css='a[href="/page/hqbsync"],a[href="xinda://site"],a.m-tile-switch{display:none!important}';
                var s=document.createElement('style');
                s.type='text/css';
                s.textContent=css;
                (document.head||document.documentElement).appendChild(s);
              }catch(e){}
            })();
        """.trimIndent()
    }

    private data class ServerSlot(val name: String, val key: String, val fallback: String)

    private val slots = listOf(
        ServerSlot("ECS 版", "xinda_erp_url_ecs", "http://116.62.39.220:3000"),
        ServerSlot("云端版", "xinda_erp_url_cloud", "https://xinda-erp-14382.app.workbuddy.host"),
    )

    private lateinit var webView: WebView

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        migrateLegacyUrlIfNeeded()
        buildUI()
        loadServer()
    }

    private fun prefs() = getSharedPreferences(PREF, Context.MODE_PRIVATE)

    // ------------------------------------------------------------------ UI
    private fun buildUI() {
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
        }

        // 顶部条：只保留「刷新 / 设置」（已去掉左侧「切换」）
        val bar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.END or Gravity.CENTER_VERTICAL
            setBackgroundColor(Color.rgb(30, 103, 255))
            val h = (52 * resources.displayMetrics.density).toInt()
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, h)
            val p = (12 * resources.displayMetrics.density).toInt()
            setPadding(p, 0, p, 0)
        }
        bar.addView(navButton("刷新") { reloadPage() })
        bar.addView(navButton("设置") { showSettings() })
        root.addView(bar)

        webView = WebView(this).apply {
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f)
        }
        setupWebView()
        root.addView(webView)
        setContentView(root)
    }

    private fun navButton(text: String, onClick: () -> Unit) = TextView(this).apply {
        this.text = text
        setTextColor(Color.WHITE)
        textSize = 16f
        gravity = Gravity.CENTER
        isClickable = true
        val p = (10 * resources.displayMetrics.density).toInt()
        val v = (8 * resources.displayMetrics.density).toInt()
        setPadding(p, v, p, v)
        setOnClickListener { onClick() }
        layoutParams = LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.MATCH_PARENT)
    }

    @SuppressLint("SetJavaScriptEnabled")
    private fun setupWebView() {
        webView.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            databaseEnabled = true
            javaScriptCanOpenWindowsAutomatically = true
            loadsImagesAutomatically = true
            loadWithOverviewMode = true
            useWideViewPort = true
            cacheMode = WebSettings.LOAD_NO_CACHE
            userAgentString = ERP_UA
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
                mixedContentMode = WebSettings.MIXED_CONTENT_ALWAYS_ALLOW
            }
        }
        webView.setLayerType(View.LAYER_TYPE_HARDWARE, null)

        webView.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView?, url: String?): Boolean {
                return handleUrl(url)
            }

            @SuppressLint("NewApi")
            override fun shouldOverrideUrlLoading(
                view: WebView?, request: WebResourceRequest?): Boolean {
                return handleUrl(request?.url?.toString())
            }

            private fun handleUrl(url: String?): Boolean {
                if (url.isNullOrBlank()) return false
                val uri = try { Uri.parse(url) } catch (_: Exception) { return false }
                // 旧的 xinda://site / xinda://erp 入口已废弃：一律吞掉，避免跳到未知协议报错
                if (uri.scheme?.lowercase() == "xinda") return true
                return false
            }

            override fun onPageFinished(view: WebView?, url: String?) {
                super.onPageFinished(view, url)
                view?.evaluateJavascript(HIDE_TILES_JS, null)
            }

            override fun onReceivedError(
                view: WebView?, errorCode: Int, description: String?, failingUrl: String?) {
                if (errorCode == ERROR_ABORTED) return
                showConnectError(description ?: "未知错误")
            }

            @SuppressLint("NewApi")
            override fun onReceivedError(
                view: WebView?, request: WebResourceRequest?, error: WebResourceError?) {
                if (error == null) return
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M &&
                    error.errorCode == ERROR_ABORTED) return
                showConnectError(
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M)
                        error.description.toString() else "连接失败")
            }
        }

        webView.webChromeClient = object : WebChromeClient() {
            override fun onJsAlert(
                view: WebView?, url: String?, message: String?, result: JsResult?): Boolean {
                messageDialog(message ?: "", "提示") { result?.confirm() }
                return true
            }

            override fun onJsConfirm(
                view: WebView?, url: String?, message: String?, result: JsResult?): Boolean {
                confirmDialog(message ?: "", onOk = { result?.confirm() },
                    onCancel = { result?.cancel() })
                return true
            }

            override fun onJsPrompt(
                view: WebView?, url: String?, message: String?, defaultValue: String?,
                result: JsPromptResult?): Boolean {
                val input = EditText(this@MainActivity).apply {
                    inputType = InputType.TYPE_CLASS_TEXT
                    setText(defaultValue ?: "")
                }
                AlertDialog.Builder(this@MainActivity)
                    .setTitle("输入")
                    .setMessage(message ?: "")
                    .setView(input)
                    .setPositiveButton("确定") { _, _ -> result?.confirm(input.text.toString()) }
                    .setNegativeButton("取消") { _, _ -> result?.cancel() }
                    .setOnCancelListener { result?.cancel() }
                    .show()
                return true
            }

            // target=_blank 等新窗口：直接在本 WebView 打开，避免空白页
            override fun onCreateWindow(
                view: WebView?, isDialog: Boolean, isUserGesture: Boolean,
                resultMsg: android.os.Message?): Boolean {
                val transport = resultMsg?.obj as? WebView.WebViewTransport ?: return false
                transport.webView = webView
                resultMsg.sendToTarget()
                return true
            }
        }
    }

    // ------------------------------------------------------------ 地址加载
    private fun activeSlot(): ServerSlot? {
        val active = prefs().getString(ACTIVE_SLOT_KEY, slots[0].key)
        return slots.firstOrNull { it.key == active }
    }

    private fun activeSlotName() = activeSlot()?.name ?: "自定义"

    private fun currentURL(): String {
        val slot = activeSlot()
        return if (slot != null) {
            prefs().getString(slot.key, slot.fallback) ?: slot.fallback
        } else {
            prefs().getString(CUSTOM_URL_KEY, slots[0].fallback) ?: slots[0].fallback
        }
    }

    private fun loadServer() {
        webView.settings.userAgentString = ERP_UA
        loadString(currentURL())
    }

    private fun loadString(text0: String) {
        var text = text0.trim()
        if (!text.startsWith("http://") && !text.startsWith("https://")) {
            text = "http://$text"
        }
        val uri = try { Uri.parse(text) } catch (_: Exception) { null }
        if (uri?.host.isNullOrBlank()) {
            toast("地址无效，请到右上角设置检查")
            return
        }
        webView.loadUrl(text)
    }

    private fun reloadPage() = loadServer()

    // ---------------------------------------------------------------- 设置
    private fun showSettings() {
        val cur = currentURL()
        val labels = mutableListOf<String>().apply {
            slots.forEach { add("ERP - ${it.name}") }
            add("自定义 ERP 地址…")
        }
        AlertDialog.Builder(this)
            .setTitle("服务器设置")
            .setMessage("当前：ERP【${activeSlotName()}】\n$cur")
            .setAdapter(ArrayAdapter(this, android.R.layout.simple_list_item_1, labels)) { _, i ->
                when {
                    i in slots.indices -> selectSlot(slots[i])
                    i == slots.size -> showCustomURLInput()
                }
            }
            .setNegativeButton("取消", null)
            .show()
    }

    private fun selectSlot(slot: ServerSlot) {
        prefs().edit().putString(ACTIVE_SLOT_KEY, slot.key).apply()
        loadServer()
    }

    private fun showCustomURLInput() {
        val input = EditText(this).apply {
            setText(currentURL())
            inputType = InputType.TYPE_TEXT_VARIATION_URI
        }
        AlertDialog.Builder(this)
            .setTitle("自定义 ERP 地址")
            .setMessage("保存后将归入【${activeSlotName()}】")
            .setView(input)
            .setNegativeButton("取消", null)
            .setPositiveButton("保存并连接") { _, _ ->
                val text = input.text.toString()
                if (text.trim().isNotEmpty()) saveCurrentSlotURL(text)
            }
            .show()
    }

    private fun saveCurrentSlotURL(url: String) {
        val slot = activeSlot()
        if (slot != null) {
            prefs().edit().putString(slot.key, url).apply()
        } else {
            prefs().edit().putString(CUSTOM_URL_KEY, url).apply()
        }
        loadServer()
    }

    // ------------------------------------------------------------ 老版迁移
    private fun migrateLegacyUrlIfNeeded() {
        if (prefs().contains(ACTIVE_SLOT_KEY)) return
        val old = prefs().getString(LEGACY_URL_KEY, "").orEmpty()
        if (old.isEmpty()) return
        if (old.contains("116.62.39.220")) {
            prefs().edit().putString(ACTIVE_SLOT_KEY, slots[0].key).apply()
        } else {
            prefs().edit()
                .putString(slots[1].key, old)
                .putString(ACTIVE_SLOT_KEY, slots[1].key)
                .apply()
        }
    }

    // -------------------------------------------------------------- 提示框
    private fun messageDialog(msg: String, title: String = "提示", onOk: (() -> Unit)? = null) {
        AlertDialog.Builder(this)
            .setTitle(title)
            .setMessage(msg)
            .setPositiveButton("好") { _, _ -> onOk?.invoke() }
            .show()
    }

    private fun confirmDialog(msg: String, onOk: () -> Unit, onCancel: () -> Unit) {
        AlertDialog.Builder(this)
            .setTitle("确认")
            .setMessage(msg)
            .setPositiveButton("确定") { _, _ -> onOk() }
            .setNegativeButton("取消") { _, _ -> onCancel() }
            .setOnCancelListener { onCancel() }
            .show()
    }

    private fun showConnectError(msg: String) {
        AlertDialog.Builder(this)
            .setTitle("连接失败")
            .setMessage("$msg\n\n请检查网络，或到右上角\"设置\"更换服务器地址")
            .setPositiveButton("重试") { _, _ -> reloadPage() }
            .setNeutralButton("设置") { _, _ -> showSettings() }
            .setNegativeButton("取消", null)
            .show()
    }

    private fun toast(msg: String) {
        Toast.makeText(this, msg, Toast.LENGTH_SHORT).show()
    }

    override fun onKeyDown(keyCode: Int, event: KeyEvent?): Boolean {
        if (keyCode == KeyEvent.KEYCODE_BACK && webView.canGoBack()) {
            webView.goBack()
            return true
        }
        return super.onKeyDown(keyCode, event)
    }
}
