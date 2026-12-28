package com.lordxhobo.drift.ui

import android.annotation.SuppressLint
import android.graphics.Bitmap
import android.webkit.CookieManager
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.foundation.Canvas
import androidx.compose.material.icons.outlined.ThumbUp as OutlinedThumbUp
import androidx.compose.material.icons.outlined.ThumbDown as OutlinedThumbDown
import androidx.compose.foundation.border
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.automirrored.filled.Reply
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.NorthWest
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.ThumbDown
import androidx.compose.material.icons.filled.MoreHoriz
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.SkipPrevious
import androidx.compose.material.icons.filled.SkipNext
import androidx.compose.material.icons.filled.PictureInPictureAlt
import androidx.compose.material.icons.filled.FullscreenExit
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.material.icons.filled.Close
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.material.icons.filled.Fullscreen
import androidx.compose.material.icons.filled.FastRewind
import androidx.compose.material.icons.filled.FastForward
import androidx.compose.material.icons.filled.OpenInFull
import androidx.compose.runtime.DisposableEffect
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.unit.IntOffset
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.lordxhobo.drift.playback.EpisodeVideo
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.History
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Schedule
import androidx.compose.material.icons.filled.SmartDisplay
import androidx.compose.material.icons.filled.ThumbUp
import androidx.compose.material.icons.filled.Forward10
import androidx.compose.material.icons.filled.Replay10
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.webkit.WebSettingsCompat
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import coil.compose.AsyncImage
import com.lordxhobo.drift.data.Track
import com.lordxhobo.drift.playback.Downloads
import com.lordxhobo.drift.playback.Playback
import com.lordxhobo.drift.youtube.YTStoryboard
import com.lordxhobo.drift.playback.Skipping
import com.lordxhobo.drift.playback.YTWeb
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import com.lordxhobo.drift.social.Inbox
import com.lordxhobo.drift.social.Social
import com.lordxhobo.drift.youtube.YTChannel
import com.lordxhobo.drift.youtube.YTComment
import com.lordxhobo.drift.youtube.YTVideo
import com.lordxhobo.drift.youtube.YTVideoDetails
import com.lordxhobo.drift.youtube.YTViewer
import kotlinx.coroutines.launch
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown

/** YouTube mode's color (Drift's own accent stays for music). */
val YTRed = Color(0xFFFF0033)

// MARK: Playing

fun YTVideo.toTrack(): Track = Track(
    id = id, title = title, artist = channel, duration = duration, artworkURL = thumbnail,
    upload = true, podcast = true, channelID = channelId, watch = true,
)

/** Plays a video (then the ones after it, like YouTube's autoplay) and opens its watch page. */
fun playVideo(v: YTVideo, after: List<YTVideo> = emptyList()) {
    val list = listOf(v) + after.filter { it.id != v.id && !it.live }
    Playback.play(list.map { it.toTrack() }, 0, v.channel.ifEmpty { "YouTube" })
    if (Nav.top != Screen.YTWatch(v.id)) Nav.open(Screen.YTWatch(v.id))
}

/** Something loaded from YouTube: the value, or why it failed (with a way to try again). */
private class Loaded<T>(val value: T?, val error: String?, val reload: () -> Unit)

@Composable
private fun <T> rememberYT(key: Any, load: suspend () -> T): Loaded<T> {
    var tick by remember { mutableStateOf(0) }
    var value by remember(key) { mutableStateOf<T?>(null) }
    var error by remember(key) { mutableStateOf<String?>(null) }
    LaunchedEffect(key, tick) {
        error = null
        runCatching { load() }.onSuccess { value = it }.onFailure { error = it.message ?: "That didn't work." }
    }
    return Loaded(value, error) { tick++ }
}

// MARK: The switch and signing in

/** At the top of Settings: music or the YouTube viewer (signing in the first time). */
@Composable
fun YTViewerSwitch() {
    Row(
        Modifier.padding(horizontal = 16.dp).padding(bottom = 12.dp).fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(DriftColors.surface)
            .clickable { flipViewer(!YTViewer.on) }.padding(14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.size(40.dp).clip(RoundedCornerShape(10.dp)).background(YTRed), contentAlignment = Alignment.Center) {
            Icon(Icons.Filled.SmartDisplay, contentDescription = null, tint = Color.White)
        }
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text("YouTube viewer", color = DriftColors.text, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
            Text(
                if (YTViewer.signedIn) "Swap Drift to videos" else "Sign in with YouTube to watch videos",
                color = DriftColors.muted, fontSize = 12.sp,
            )
        }
        Switch(
            checked = YTViewer.on, onCheckedChange = { flipViewer(it) },
            colors = SwitchDefaults.colors(checkedTrackColor = YTRed, checkedThumbColor = Color.White),
        )
    }
}

private fun flipViewer(on: Boolean) {
    if (on && !YTViewer.signedIn) {
        Nav.open(Screen.YTSignIn)
        return
    }
    YTViewer.turn(on)
    Nav.back()
    Nav.tab = if (on) Tab.YT_HOME else Tab.HOME
}

/** Hides passkey support (or Google asks for a security key first) and Chromium's hints (or Google refuses the web view). */
private const val HIDE_SCRIPT = """(() => {
  try { Object.defineProperty(Navigator.prototype, 'userAgentData', { get: () => undefined, configurable: true }) } catch (e) {}
  try { Object.defineProperty(window, 'PublicKeyCredential', { value: undefined, configurable: true }) } catch (e) {}
  try {
    const refuse = () => Promise.reject(new DOMException('Not supported here', 'NotSupportedError'))
    if (navigator.credentials) {
      Object.defineProperty(navigator.credentials, 'get', { value: refuse, configurable: true })
      Object.defineProperty(navigator.credentials, 'create', { value: refuse, configurable: true })
    }
  } catch (e) {}
})()"""

@SuppressLint("SetJavaScriptEnabled")
@Composable
fun YTSignInScreen() {
    var web by remember { mutableStateOf(false) }
    Column(Modifier.fillMaxSize()) {
        BackBar("Sign in to YouTube")
        if (!web) {
            Column(Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
                Box(Modifier.size(60.dp).clip(RoundedCornerShape(16.dp)).background(YTRed), contentAlignment = Alignment.Center) {
                    Icon(Icons.Filled.SmartDisplay, contentDescription = null, tint = Color.White, modifier = Modifier.size(34.dp))
                }
                Text("Sign in to watch YouTube", color = DriftColors.text, fontSize = 24.sp, fontWeight = FontWeight.ExtraBold)
                Text(
                    "The viewer uses your own YouTube account, so YouTube sees a signed-in viewer, and your subscriptions, Watch later and history come with it.",
                    color = DriftColors.text2, fontSize = 15.sp, lineHeight = 21.sp,
                )
                Text(
                    "Use an account you don't mind Drift using. Each phone or computer signs in on its own, and Google's own page does the signing in.",
                    color = DriftColors.muted, fontSize = 13.sp, lineHeight = 18.sp,
                    modifier = Modifier.clip(RoundedCornerShape(12.dp)).background(DriftColors.surface).padding(12.dp),
                )
                Box(
                    Modifier.fillMaxWidth().heightIn(min = 52.dp).clip(RoundedCornerShape(26.dp)).background(Color.White).clickable { web = true },
                    contentAlignment = Alignment.Center,
                ) { Text("Sign in with Google", color = Color(0xFF111111), fontSize = 16.sp, fontWeight = FontWeight.Bold) }
            }
        } else {
            AndroidView(
                modifier = Modifier.fillMaxSize(),
                factory = { ctx ->
                    WebView(ctx).apply {
                        settings.javaScriptEnabled = true
                        settings.domStorageEnabled = true
                        settings.userAgentString = YTViewer.SIGNIN_UA
                        CookieManager.getInstance().setAcceptCookie(true)
                        CookieManager.getInstance().setAcceptThirdPartyCookies(this, true)
                        // Web views tell sites they're an app (a header Google checks): not here.
                        if (WebViewFeature.isFeatureSupported(WebViewFeature.REQUESTED_WITH_HEADER_ALLOW_LIST)) {
                            WebSettingsCompat.setRequestedWithHeaderOriginAllowList(settings, emptySet())
                        }
                        if (WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)) {
                            WebViewCompat.addDocumentStartJavaScript(this, HIDE_SCRIPT, setOf("*"))
                        }
                        webViewClient = object : WebViewClient() {
                            override fun onPageStarted(view: WebView, url: String?, favicon: Bitmap?) = check(url)
                            override fun onPageFinished(view: WebView, url: String?) = check(url)
                            private fun check(url: String?) {
                                if (url == null || !(url.startsWith("https://www.youtube.com") || url.startsWith("https://m.youtube.com"))) return
                                CookieManager.getInstance().flush()
                                if (YTViewer.signedInWith(CookieManager.getInstance().getCookie("https://www.youtube.com"))) {
                                    YTViewer.turn(true)
                                    // Out of sign-in (and Settings) into the viewer.
                                    while (Nav.back()) Unit
                                    Nav.tab = Tab.YT_HOME
                                }
                            }
                        }
                        loadUrl("https://accounts.google.com/ServiceLogin?service=youtube&continue=https%3A%2F%2Fwww.youtube.com%2F")
                    }
                },
            )
        }
    }
}

// MARK: Pieces

@Composable
private fun VideoCard(v: YTVideo, list: List<YTVideo>) {
    Column(Modifier.fillMaxWidth().clickable { playVideo(v, list.drop(list.indexOf(v) + 1)) }.padding(bottom = 18.dp)) {
        Box(Modifier.fillMaxWidth().aspectRatio(16f / 9f).background(DriftColors.surface)) {
            AsyncImage(model = v.thumbnail, contentDescription = null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
            LengthBadge(v, Modifier.align(Alignment.BottomEnd).padding(8.dp))
        }
        Row(Modifier.padding(start = 14.dp, end = 14.dp, top = 10.dp)) {
            Column(Modifier.weight(1f)) {
                Text(v.title, color = DriftColors.text, fontSize = 15.sp, fontWeight = FontWeight.Bold, lineHeight = 20.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                Text(
                    listOf(v.channel, v.views, v.published).filter { it.isNotEmpty() }.joinToString(" · "),
                    color = DriftColors.muted, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.padding(top = 3.dp).clickable(enabled = v.channelId != null) { v.channelId?.let { Nav.open(Screen.YTChannel(it)) } },
                )
            }
        }
    }
}

@Composable
private fun LengthBadge(v: YTVideo, modifier: Modifier) {
    val d = v.duration
    if (!v.live && d == null) return
    Text(
        if (v.live) "LIVE" else formatSeconds(d ?: 0.0),
        color = Color.White, fontSize = 11.sp, fontWeight = FontWeight.Bold,
        modifier = modifier.clip(RoundedCornerShape(4.dp)).background(if (v.live) YTRed else Color.Black.copy(alpha = 0.8f)).padding(horizontal = 5.dp, vertical = 2.dp),
    )
}

private fun formatSeconds(s: Double): String {
    val t = s.toLong()
    val h = t / 3600
    val m = (t % 3600) / 60
    val sec = t % 60
    return if (h > 0) "%d:%02d:%02d".format(h, m, sec) else "%d:%02d".format(m, sec)
}

@Composable
private fun SmallVideoRow(v: YTVideo, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().clickable(onClick = onClick).padding(horizontal = 14.dp, vertical = 6.dp)) {
        Box(Modifier.width(150.dp).aspectRatio(16f / 9f).clip(RoundedCornerShape(8.dp)).background(DriftColors.surface)) {
            AsyncImage(model = v.thumbnail, contentDescription = null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
            LengthBadge(v, Modifier.align(Alignment.BottomEnd).padding(4.dp))
        }
        Spacer(Modifier.width(10.dp))
        Column(Modifier.weight(1f)) {
            Text(v.title, color = DriftColors.text, fontSize = 13.sp, fontWeight = FontWeight.Bold, maxLines = 2, overflow = TextOverflow.Ellipsis)
            Text(v.channel, color = DriftColors.muted, fontSize = 12.sp, maxLines = 1)
            Text(listOf(v.views, v.published).filter { it.isNotEmpty() }.joinToString(" · "), color = DriftColors.muted, fontSize = 12.sp, maxLines = 1)
        }
    }
}

@Composable
private fun Avatarish(url: String?, size: androidx.compose.ui.unit.Dp) {
    Box(Modifier.size(size).clip(CircleShape).background(DriftColors.surface2)) {
        if (url != null) AsyncImage(model = url, contentDescription = null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
    }
}

@Composable
private fun Chip(label: String, on: Boolean, onClick: () -> Unit) {
    Text(
        label, color = if (on) Color.Black else DriftColors.text, fontSize = 13.sp, fontWeight = FontWeight.SemiBold,
        modifier = Modifier.clip(RoundedCornerShape(8.dp)).background(if (on) DriftColors.text else DriftColors.surface2)
            .clickable(onClick = onClick).padding(horizontal = 14.dp, vertical = 7.dp),
    )
}

@Composable
private fun Failed(error: String, reload: () -> Unit) {
    Column(Modifier.fillMaxWidth().padding(24.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(error, color = DriftColors.muted, fontSize = 14.sp)
        Chip("Try again", false, reload)
    }
}

@Composable
private fun Spinning() {
    Box(Modifier.fillMaxWidth().padding(30.dp), contentAlignment = Alignment.Center) { CircularProgressIndicator(color = YTRed) }
}

/** A page of video cards (after an optional header), with loading, failure and empty states. */
@Composable
private fun VideoList(title: String?, loaded: Loaded<List<YTVideo>>, empty: String, back: Boolean, header: @Composable () -> Unit = {}, filter: (YTVideo) -> Boolean = { true }, tab: Tab? = null) {
    val list = loaded.value?.filter(filter)
    val listState = androidx.compose.foundation.lazy.rememberLazyListState()
    var refreshing by remember { mutableStateOf(false) }
    // The dock's tab tapped again: up to the top, or (already there) refreshed.
    val seen = remember { mutableStateOf(Nav.reselectCount) }
    LaunchedEffect(Nav.reselectCount) {
        if (Nav.reselectCount == seen.value) return@LaunchedEffect
        seen.value = Nav.reselectCount
        if (tab == null || Nav.reselectTab != tab) return@LaunchedEffect
        if (listState.firstVisibleItemIndex == 0 && listState.firstVisibleItemScrollOffset < 8) {
            refreshing = true
            loaded.reload()
        } else listState.animateScrollToItem(0)
    }
    LaunchedEffect(loaded.value, loaded.error) { refreshing = false }
    // The first few get their sound and picture found now, so they start the moment they're tapped.
    LaunchedEffect(list?.firstOrNull()?.id) {
        val first = list.orEmpty().filter { !it.live }.take(4)
        kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
            first.forEach { v ->
                runCatching { com.lordxhobo.drift.youtube.YouTube.audio(v.id) }
                runCatching { com.lordxhobo.drift.youtube.YouTube.video(v.id, EpisodeVideo.quality) }
            }
        }
    }
    LazyColumn(Modifier.fillMaxSize().background(RT.bg), state = listState, contentPadding = PaddingValues(bottom = 100.dp)) {
        if (back) item { RTBackBar(title ?: "") }
        item { header() }
        if (refreshing) item { Box(Modifier.fillMaxWidth().padding(vertical = 10.dp), contentAlignment = Alignment.Center) { CircularProgressIndicator(color = RT.red, strokeWidth = 2.dp, modifier = Modifier.size(24.dp)) } }
        when {
            list == null && loaded.error != null -> item { RTFailed(loaded.error, loaded.reload) }
            list == null -> item { RTSpinning() }
            list.isEmpty() -> item { Text(empty, style = RT.style(14.sp, color = RT.grey), modifier = Modifier.fillMaxWidth().padding(30.dp)) }
            else -> items(list, key = { it.id }) { RTVideoCard(it, list) }
        }
    }
}

@Composable
private fun RTBackBar(title: String) {
    Row(Modifier.fillMaxWidth().height(52.dp), verticalAlignment = Alignment.CenterVertically) {
        IconButton(onClick = { Nav.back() }) {
            Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back", tint = Color.White)
        }
        Text(title, style = RT.style(17.sp, FontWeight.Bold), maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

@Composable
private fun RTFailed(error: String, reload: () -> Unit) {
    Column(Modifier.fillMaxWidth().padding(30.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(error, style = RT.style(14.sp, color = RT.grey))
        RTPill("Try again", false, reload)
    }
}

@Composable
private fun RTSpinning() {
    Box(Modifier.fillMaxWidth().padding(40.dp), contentAlignment = Alignment.Center) { CircularProgressIndicator(color = RT.red) }
}

// MARK: Tabs

/** Home: what YouTube recommends for you (your subscriptions when it has nothing). */
@Composable
fun YTHomeScreen() {
    val loaded = rememberYT("home") {
        YTViewer.feed(YTViewer.Feed.HOME).ifEmpty { YTViewer.feed(YTViewer.Feed.SUBSCRIPTIONS) }
    }
    LaunchedEffect(Unit) { YTViewer.loadAccount() }
    VideoList(null, loaded, "Nothing to show yet. Watch a few videos and YouTube fills this in.", back = false, header = { RTHeader() }, tab = Tab.YT_HOME)
}

@Composable
fun YTFeedScreen(feed: YTViewer.Feed) {
    val scope = rememberCoroutineScope()
    var removed by remember(feed) { mutableStateOf(setOf<String>()) }
    // Watch later and Liked videos: "Remove from …" in each video's menu.
    val removal = if (feed == YTViewer.Feed.WATCH_LATER || feed == YTViewer.Feed.LIKED) ListRemoval(feed.title) { id ->
        removed = removed + id
        scope.launch { runCatching { if (feed == YTViewer.Feed.LIKED) YTViewer.removeLike(id) else YTViewer.setSaved(id, "WL", false) } }
    } else null
    androidx.compose.runtime.CompositionLocalProvider(LocalListRemoval provides removal) {
        VideoList(feed.title, rememberYT(feed) { YTViewer.feed(feed) }, "Nothing here yet.", back = true, filter = { it.id !in removed })
    }
}

/** Search: the field at the top, recent searches and YouTube's suggestions while typing, then the videos. */
@Composable
fun YTSearchScreen() {
    val context = LocalContext.current
    val prefs = remember { context.getSharedPreferences("drift.youtube", android.content.Context.MODE_PRIVATE) }
    var q by remember { mutableStateOf("") }
    var asked by remember { mutableStateOf("") }
    var typing by remember { mutableStateOf(true) }
    var recent by remember { mutableStateOf(prefs.getString("recentSearches", "").orEmpty().split('\n').filter { it.isNotBlank() }) }
    var suggestions by remember { mutableStateOf<List<String>>(emptyList()) }
    val focus = remember { androidx.compose.ui.focus.FocusRequester() }
    val keyboard = androidx.compose.ui.platform.LocalSoftwareKeyboardController.current
    LaunchedEffect(Unit) { if (asked.isEmpty()) runCatching { focus.requestFocus() } }
    LaunchedEffect(q) {
        val text = q.trim()
        if (text.isEmpty()) { suggestions = emptyList(); return@LaunchedEffect }
        kotlinx.coroutines.delay(200)
        suggestions = YTViewer.suggestions(text)
    }
    fun submit(text: String) {
        val t = text.trim()
        if (t.isEmpty()) return
        q = t
        recent = (listOf(t) + recent.filter { !it.equals(t, ignoreCase = true) }).take(15)
        prefs.edit().putString("recentSearches", recent.joinToString("\n")).apply()
        asked = t
        typing = false
        keyboard?.hide()
    }
    val loaded = rememberYT(asked) { if (asked.isBlank()) emptyList() else YTViewer.search(asked) }
    Column(Modifier.fillMaxSize().background(RT.bg)) {
        Row(Modifier.fillMaxWidth().height(48.dp).padding(start = 8.dp, end = 5.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = { Nav.back() }) { Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back", tint = Color.White) }
            Row(
                Modifier.weight(1f).height(36.dp).clip(CircleShape).background(RT.field).padding(start = 16.dp, end = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                androidx.compose.foundation.text.BasicTextField(
                    value = q,
                    onValueChange = { q = it; typing = true },
                    singleLine = true,
                    textStyle = RT.style(15.sp),
                    cursorBrush = androidx.compose.ui.graphics.SolidColor(RT.red),
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                    keyboardActions = KeyboardActions(onSearch = { submit(q) }),
                    modifier = Modifier.weight(1f).focusRequester(focus).onFocusChanged { if (it.isFocused) typing = true },
                    decorationBox = { inner ->
                        Box(contentAlignment = Alignment.CenterStart) {
                            if (q.isEmpty()) Text("Search YouTube", style = RT.style(15.sp, color = RT.grey))
                            inner()
                        }
                    },
                )
                IconButton(onClick = { submit(q) }, modifier = Modifier.size(36.dp)) {
                    Icon(Icons.Filled.Search, contentDescription = "Search", tint = Color.White, modifier = Modifier.size(24.dp))
                }
            }
        }
        if (asked.isNotEmpty() && !typing) {
            VideoList(null, loaded, "No videos found.", back = false)
        } else {
            val typed = q.isNotBlank()
            LazyColumn(Modifier.fillMaxSize()) {
                items((if (typed) suggestions else recent).distinct(), key = { it }) { item ->
                    Row(
                        Modifier.fillMaxWidth().height(48.dp).clickable { submit(item) }.padding(start = RT.margin, end = 4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Icon(if (typed) Icons.Filled.Search else Icons.Filled.History, contentDescription = null, tint = RT.grey, modifier = Modifier.size(20.dp))
                        Text(item, style = RT.style(15.sp, FontWeight.SemiBold), maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f).padding(start = 14.dp))
                        IconButton(onClick = { q = item; typing = true }) {
                            Icon(Icons.Filled.NorthWest, contentDescription = "Put $item in the search", tint = RT.grey, modifier = Modifier.size(18.dp))
                        }
                    }
                }
            }
        }
    }
}

/** Subscriptions: your channels in a sideways row (a red ring when they have something new), filters, then their newest videos. */
@Composable
fun YTSubscriptionsScreen() {
    val channels = rememberYT("channels") { YTViewer.channels() }
    val loaded = rememberYT("subscriptions") { YTViewer.feed(YTViewer.Feed.SUBSCRIPTIONS) }
    var chip by remember { mutableStateOf(0) }
    VideoList(
        title = null, loaded = loaded, empty = if (chip == 0) "Nothing new from your subscriptions." else "Nothing here right now.", back = false, tab = Tab.YT_SUBS,
        header = {
            Column {
                RTHeader()
                val list = channels.value
                if (list == null) {
                    if (channels.error == null) Box(Modifier.fillMaxWidth().height(70.dp), contentAlignment = Alignment.Center) { CircularProgressIndicator(color = RT.red) }
                } else if (list.isNotEmpty()) {
                    Row(Modifier.horizontalScroll(rememberScrollState()).padding(horizontal = RT.margin), horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                        list.forEach { c ->
                            Column(
                                Modifier.width(60.dp).clickable { Nav.open(Screen.YTChannel(c.id)) },
                                horizontalAlignment = Alignment.CenterHorizontally,
                            ) {
                                Box(
                                    Modifier.size(52.dp).clip(CircleShape).then(if (c.fresh) Modifier.border(2.3.dp, RT.red, CircleShape) else Modifier),
                                    contentAlignment = Alignment.Center,
                                ) { RTAvatar(c.avatar, c.name, 44.dp) }
                                Text(c.name, style = RT.style(11.sp, FontWeight.Medium, if (c.fresh) Color(0xFFDDDDDD) else RT.grey), maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 8.dp))
                            }
                        }
                    }
                }
                RTChips(listOf("All", "Today", "Videos", "Live"), chip, { chip = it }, Modifier.padding(vertical = 16.dp))
            }
        },
        filter = { v ->
            when (chip) {
                1 -> v.live || listOf("second", "minute", "hour").any { v.published.lowercase().contains(it) }
                2 -> !v.live
                3 -> v.live
                else -> true
            }
        },
    )
}

/** You: your account, history, playlists, downloads, the way back to music, and settings. */
@Composable
fun YTLibraryScreen() {
    LaunchedEffect(Unit) { YTViewer.loadAccount() }
    val a = YTViewer.account
    val history = rememberYT("history") { YTViewer.feed(YTViewer.Feed.HISTORY) }
    val later = rememberYT("later") { YTViewer.feed(YTViewer.Feed.WATCH_LATER) }
    val liked = rememberYT("liked") { YTViewer.feed(YTViewer.Feed.LIKED) }
    LazyColumn(Modifier.fillMaxSize().background(RT.bg), contentPadding = PaddingValues(bottom = 100.dp)) {
        item { RTHeader() }
        item {
            Row(Modifier.padding(horizontal = RT.margin, vertical = 2.dp), verticalAlignment = Alignment.CenterVertically) {
                RTAvatar(a?.avatar, a?.name.orEmpty(), 56.dp)
                Spacer(Modifier.width(12.dp))
                Column {
                    Text(a?.name ?: "YouTube", style = RT.style(18.sp, FontWeight.Bold), maxLines = 1)
                    val handle = a?.handle.orEmpty()
                    val id = a?.channelId
                    if (id != null) {
                        Text((if (handle.isEmpty()) "" else "$handle • ") + "View channel ›", style = RT.style(12.sp, color = RT.grey), modifier = Modifier.clickable { Nav.open(Screen.YTChannel(id)) })
                    } else if (handle.isNotEmpty()) Text(handle, style = RT.style(12.sp, color = RT.grey))
                }
            }
        }
        item { SectionTitle("History", Modifier.padding(top = 24.dp)) { Nav.open(Screen.YTFeed(YTViewer.Feed.HISTORY)) } }
        item {
            val list = history.value
            when {
                list == null && history.error != null -> Text(history.error, style = RT.style(13.sp, color = RT.grey), modifier = Modifier.padding(horizontal = RT.margin))
                list == null -> Box(Modifier.fillMaxWidth().height(90.dp), contentAlignment = Alignment.Center) { CircularProgressIndicator(color = RT.red) }
                list.isEmpty() -> Text("Videos you watch show up here.", style = RT.style(13.sp, color = RT.grey), modifier = Modifier.padding(horizontal = RT.margin))
                else -> {
                    val shown = list.take(15)
                    Row(Modifier.horizontalScroll(rememberScrollState()).padding(horizontal = RT.margin), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        shown.forEach { RTSmallTile(it, shown) }
                    }
                }
            }
        }
        item { SectionTitle("Playlists", Modifier.padding(top = 22.dp), null) }
        item {
            Row(Modifier.padding(horizontal = RT.margin), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                PlaylistTile("Watch later", YTViewer.Feed.WATCH_LATER, later.value, Modifier.weight(1f))
                PlaylistTile("Liked videos", YTViewer.Feed.LIKED, liked.value, Modifier.weight(1f))
            }
        }
        item {
            Column(Modifier.padding(top = 18.dp)) {
                YouRow("Downloads", "Songs and videos saved on this phone", { Icon(Icons.Filled.Download, null, tint = Color.White, modifier = Modifier.size(24.dp)) }) {
                    Nav.open(Screen.Storage)
                }
                YouRow("Switch to Drift Music", "Your songs, playlists and podcasts", { DriftBars() }) {
                    YTViewer.turn(false)
                    Nav.tab = Tab.HOME
                }
                YouRow("Settings", null, { Icon(Icons.Filled.Settings, null, tint = Color.White, modifier = Modifier.size(24.dp)) }) {
                    Nav.open(Screen.Settings)
                }
                Text(
                    "Sign out of YouTube", style = RT.style(14.sp, FontWeight.SemiBold, RT.red),
                    modifier = Modifier.fillMaxWidth().clickable {
                        YTViewer.signOut()
                        Nav.tab = Tab.HOME
                    }.padding(horizontal = RT.margin, vertical = 15.dp),
                )
            }
        }
    }
}

@Composable
private fun SectionTitle(title: String, modifier: Modifier = Modifier, viewAll: (() -> Unit)?) {
    Row(modifier.fillMaxWidth().padding(horizontal = RT.margin).padding(bottom = 12.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(title, style = RT.style(16.sp, FontWeight.Bold), modifier = Modifier.weight(1f))
        if (viewAll != null) Text("View all", style = RT.style(12.sp, FontWeight.Medium, RT.grey), modifier = Modifier.clickable(onClick = viewAll))
    }
}

@Composable
private fun PlaylistTile(title: String, feed: YTViewer.Feed, videos: List<YTVideo>?, modifier: Modifier) {
    Column(modifier.clickable { Nav.open(Screen.YTFeed(feed)) }) {
        Box {
            // A second edge behind it, so it reads as a playlist.
            Box(Modifier.padding(horizontal = 12.dp).fillMaxWidth().height(12.dp).offset(y = (-5).dp).clip(RoundedCornerShape(8.dp)).background(Color(0xFF404040)))
            Box(Modifier.fillMaxWidth().aspectRatio(16f / 9f).clip(RoundedCornerShape(10.dp)).background(RT.card)) {
                videos?.firstOrNull()?.let { AsyncImage(model = it.thumbnail, contentDescription = null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize()) }
                Box(
                    Modifier.align(Alignment.BottomEnd).padding(6.dp).size(width = 26.dp, height = 18.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.6f)),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(if (feed == YTViewer.Feed.LIKED) Icons.Filled.ThumbUp else Icons.Filled.Schedule, null, tint = Color.White, modifier = Modifier.size(12.dp))
                }
            }
        }
        Text(title, style = RT.style(12.sp, FontWeight.SemiBold), modifier = Modifier.padding(top = 8.dp))
    }
}

@Composable
private fun YouRow(title: String, subtitle: String?, icon: @Composable () -> Unit, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().height(52.dp).clickable(onClick = onClick).padding(horizontal = RT.margin), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.width(28.dp), contentAlignment = Alignment.Center) { icon() }
        Column(Modifier.weight(1f).padding(start = 14.dp)) {
            Text(title, style = RT.style(15.sp, FontWeight.SemiBold))
            if (subtitle != null) Text(subtitle, style = RT.style(11.sp, color = RT.grey))
        }
        Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, tint = RT.grey)
    }
}

/** Drift's four green bars (the way back to music). */
@Composable
private fun DriftBars() {
    Canvas(Modifier.size(width = 22.dp, height = 22.dp)) {
        val hs = listOf(14f, 9f, 18f, 11f)
        val w = 3.6.dp.toPx()
        val gap = 2.4.dp.toPx()
        hs.forEachIndexed { i, h ->
            val hp = h.dp.toPx()
            drawRoundRect(Color(0xFF1ED760), Offset(i * (w + gap), (size.height - hp) / 2), Size(w, hp), CornerRadius(w / 2))
        }
    }
}

@Composable
fun YTChannelScreen(id: String) {
    val loaded = rememberYT(id) { YTViewer.channel(id) }
    val own = YTViewer.account?.channelId == id
    var subscribed by remember(id) { mutableStateOf<Boolean?>(null) }
    val channel = loaded.value?.first
    VideoList(
        title = channel?.name ?: "", back = true, empty = "No videos.",
        loaded = Loaded(loaded.value?.second, loaded.error, loaded.reload),
        header = {
            if (channel != null) {
                Row(Modifier.padding(horizontal = RT.margin).padding(bottom = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                    RTAvatar(channel.avatar, channel.name, 56.dp)
                    Spacer(Modifier.width(12.dp))
                    Text(channel.name, style = RT.style(18.sp, FontWeight.Bold), modifier = Modifier.weight(1f), maxLines = 2)
                    if (own) Text("Your channel", style = RT.style(12.sp, color = RT.grey))
                    else SubscribeButton(id, subscribed ?: false) { subscribed = it }
                }
            }
        },
    )
}

@Composable
private fun SubscribeButton(channelId: String, subscribed: Boolean, onChange: (Boolean) -> Unit) {
    val scope = rememberCoroutineScope()
    var busy by remember { mutableStateOf(false) }
    Box(
        Modifier.height(32.dp).clip(CircleShape).background(if (subscribed) RT.button else RT.red)
            .clickable(enabled = !busy && channelId.isNotEmpty()) {
                busy = true
                scope.launch {
                    runCatching { YTViewer.subscribe(channelId, !subscribed) }
                        .onSuccess { onChange(!subscribed) }
                        .onFailure { com.lordxhobo.drift.social.Jam.notice = it.message }
                    busy = false
                }
            }.padding(horizontal = 16.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(if (subscribed) "Subscribed" else "Subscribe", style = RT.style(13.sp, FontWeight.SemiBold))
    }
}

// MARK: Watching

@Composable
fun YTWatchScreen(id: String) {
    val loaded = rememberYT("video:$id") { YTViewer.video(id) }
    val d: YTVideoDetails? = loaded.value
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    val t = Playback.current?.takeIf { it.id == id }
    var subscribed by remember(id) { mutableStateOf<Boolean?>(null) }
    var more by remember(id) { mutableStateOf(false) }
    var started by remember(id) { mutableStateOf(false) }
    var showComments by remember(id) { mutableStateOf(false) }
    var firstComment by remember(id) { mutableStateOf<YTComment?>(null) }
    var rating by remember(id) { mutableStateOf(0) }
    var menu by remember { mutableStateOf(false) }
    // Opened from a link, history or the mini player while something else plays: start this one.
    // (Even when its details didn't load.)
    LaunchedEffect(d, loaded.error) {
        if ((d != null || loaded.error != null) && !started && Playback.current?.id != id) {
            started = true
            playVideo(
                YTVideo(id, d?.title ?: "YouTube video", d?.channel?.name.orEmpty(), d?.channel?.id, "https://i.ytimg.com/vi/$id/hqdefault.jpg", null, d?.views.orEmpty(), d?.published.orEmpty(), false),
                d?.related.orEmpty(),
            )
        }
    }
    LaunchedEffect(d?.commentsToken) {
        val token = d?.commentsToken ?: return@LaunchedEffect
        firstComment = runCatching { YTViewer.comments(token).comments.firstOrNull() }.getOrNull()
    }
    // This one ended and the next video started by itself: follow it, like YouTube.
    val now = Playback.current
    LaunchedEffect(now?.id) {
        if (now != null && now.id != id && now.watch == true && System.currentTimeMillis() - Playback.naturalEndAt < 3000 && Nav.top == Screen.YTWatch(id)) {
            Nav.open(Screen.YTWatch(now.id))
        }
    }
    val say: (String?) -> Unit = { com.lordxhobo.drift.social.Jam.notice = it }
    fun rate(r: Int) {
        val was = rating
        rating = if (rating == r) 0 else r
        if (rating == 0) return
        scope.launch {
            runCatching { if (rating == 1) YTViewer.like(id) else YTViewer.dislike(id) }
                .onSuccess { say(if (rating == 1) "Liked" else "Disliked") }
                .onFailure { rating = was; say(it.message) }
        }
    }
    Column(Modifier.fillMaxSize().background(RT.bg)) {
        if (t != null) YTPlayer(t) else Box(Modifier.fillMaxWidth().aspectRatio(16f / 9f).background(Color.Black), contentAlignment = Alignment.Center) { CircularProgressIndicator(color = RT.red) }
        val related = d?.related.orEmpty().take(20)
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 24.dp)) {
            item {
                Column(Modifier.padding(horizontal = RT.margin)) {
                    Text(d?.title ?: t?.title ?: "", style = RT.style(18.sp, FontWeight.Bold, lineHeight = 23.sp), maxLines = if (more) Int.MAX_VALUE else 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 12.dp))
                    if (d != null) {
                        Text(
                            androidx.compose.ui.text.buildAnnotatedString {
                                pushStyle(androidx.compose.ui.text.SpanStyle(color = RT.grey))
                                append(listOf(d.channel.name, d.views, d.published).filter { it.isNotEmpty() }.joinToString(" • "))
                                pop()
                                pushStyle(androidx.compose.ui.text.SpanStyle(color = Color.White, fontWeight = FontWeight.SemiBold))
                                append(if (more) "  less" else "  more")
                                pop()
                            },
                            style = RT.style(12.sp),
                            modifier = Modifier.padding(top = 8.dp).clickable { more = !more },
                        )
                        if (more && d.description.isNotEmpty()) Text(d.description, style = RT.style(13.sp, color = Color(0xFFD9D9D9), lineHeight = 18.sp), modifier = Modifier.padding(top = 8.dp))
                        // The channel's picture and Subscribe; like/dislike, share and more.
                        Row(Modifier.fillMaxWidth().padding(top = 14.dp), verticalAlignment = Alignment.CenterVertically) {
                            Box(Modifier.clip(CircleShape).clickable(enabled = d.channel.id.isNotEmpty()) { Nav.open(Screen.YTChannel(d.channel.id)) }) {
                                RTAvatar(d.channel.avatar, d.channel.name, 32.dp)
                            }
                            Spacer(Modifier.width(8.dp))
                            if (YTViewer.account?.channelId != d.channel.id) SubscribeButton(d.channel.id, subscribed ?: d.subscribed) { subscribed = it }
                            Spacer(Modifier.weight(1f))
                            Row(Modifier.height(32.dp).clip(CircleShape).background(RT.button), verticalAlignment = Alignment.CenterVertically) {
                                Row(Modifier.fillMaxHeight().clickable { rate(1) }.padding(start = 12.dp, end = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                                    Icon(if (rating == 1) Icons.Filled.ThumbUp else Icons.Outlined.OutlinedThumbUp, contentDescription = "Like", tint = Color.White, modifier = Modifier.size(17.dp))
                                    if (d.likes.isNotEmpty()) Text(d.likes, style = RT.style(12.sp, FontWeight.SemiBold), modifier = Modifier.padding(start = 5.dp))
                                }
                                Box(Modifier.width(1.dp).height(18.dp).background(Color(0xFF4D4D4D)))
                                Box(Modifier.fillMaxHeight().clickable { rate(-1) }.padding(horizontal = 11.dp), contentAlignment = Alignment.Center) {
                                    Icon(if (rating == -1) Icons.Filled.ThumbDown else Icons.Outlined.OutlinedThumbDown, contentDescription = "Dislike", tint = Color.White, modifier = Modifier.size(17.dp))
                                }
                            }
                            Spacer(Modifier.width(8.dp))
                            RoundButton(Icons.AutoMirrored.Filled.Reply, "Share") {
                                val send = android.content.Intent(android.content.Intent.ACTION_SEND).apply {
                                    type = "text/plain"
                                    putExtra(android.content.Intent.EXTRA_TEXT, "https://www.youtube.com/watch?v=$id")
                                }
                                context.startActivity(android.content.Intent.createChooser(send, null))
                            }
                            Spacer(Modifier.width(8.dp))
                            Box {
                                RoundButton(Icons.Filled.MoreHoriz, "More") { menu = true }
                                androidx.compose.material3.DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                                    androidx.compose.material3.DropdownMenuItem(text = { Text("Save to Watch later") }, onClick = {
                                        menu = false
                                        scope.launch { runCatching { YTViewer.watchLater(id) }.onSuccess { say("Saved to Watch later") }.onFailure { say(it.message) } }
                                    })
                                    androidx.compose.material3.DropdownMenuItem(text = { Text("Save to playlist") }, onClick = {
                                        menu = false
                                        RTSave.video = id to (t?.title ?: "")
                                    })
                                    if (t != null) androidx.compose.material3.DropdownMenuItem(text = { Text("Download") }, onClick = { menu = false; Downloads.download(t); say("Downloading") })
                                    if (t != null && Social.me != null) androidx.compose.material3.DropdownMenuItem(text = { Text("Send to a friend") }, onClick = { menu = false; Inbox.sending = t })
                                    val sb = Skipping.sponsors
                                    androidx.compose.material3.DropdownMenuItem(text = { Text("SponsorBlock: ${if (sb) "on" else "off"}") }, onClick = { menu = false; Skipping.changeSponsors(!sb) })
                                }
                            }
                        }
                        // "Comments 1.2K" and the first one; tap to read them all (here, under it).
                        Column(
                            Modifier.padding(top = 16.dp).fillMaxWidth().clip(RoundedCornerShape(RT.corner)).background(RT.card)
                                .clickable(enabled = d.commentsToken != null) { showComments = !showComments }.padding(12.dp),
                        ) {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Text("Comments", style = RT.style(14.sp, FontWeight.Bold))
                                Text(d.commentCount, style = RT.style(12.sp, color = RT.grey), modifier = Modifier.padding(start = 8.dp).weight(1f))
                                if (d.commentsToken != null) Icon(if (showComments) Icons.Filled.KeyboardArrowUp else Icons.Filled.KeyboardArrowDown, null, tint = RT.grey)
                            }
                            val c = firstComment
                            if (!showComments) {
                                if (c != null) {
                                    Row(Modifier.padding(top = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                                        RTAvatar(c.authorAvatar, c.author, 20.dp)
                                        Text(c.text, style = RT.style(12.sp, color = Color(0xFFDDDDDD)), maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(start = 8.dp))
                                    }
                                } else {
                                    Text(if (d.commentsToken == null) "Comments are off for this video." else "Tap to read the comments.", style = RT.style(12.sp, color = RT.grey), modifier = Modifier.padding(top = 10.dp))
                                }
                            }
                        }
                    }
                }
            }
            if (showComments) item { Box(Modifier.padding(top = 12.dp)) { Comments(id, d?.commentsToken) } }
            item { Spacer(Modifier.height(24.dp)) }
            items(related, key = { "next-" + it.id }) { v -> RTVideoCard(v, related) }
        }
    }
}

@Composable
private fun RoundButton(icon: androidx.compose.ui.graphics.vector.ImageVector, label: String, onClick: () -> Unit) {
    Box(Modifier.size(32.dp).clip(CircleShape).background(RT.button).clickable(onClick = onClick), contentAlignment = Alignment.Center) {
        Icon(icon, contentDescription = label, tint = Color.White, modifier = Modifier.size(17.dp))
    }
}

/** The video with YouTube-style controls: tap to show them, double-tap a side to jump 10 s, the timeline with SponsorBlock's parts. */
/**
 * The video with YouTube-style controls: tap to show them (and the timeline), double-tap a side to jump 10 s
 * (keep tapping that side for 20, 30, …), back and ahead 10 s buttons, quality and full screen. All of it hides
 * again after a few seconds of playing. Full screen uses the same, with X at the top right.
 */
@Composable
private fun YTPlayer(t: Track, fullScreen: Boolean = false, onClose: (() -> Unit)? = null) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var controls by remember { mutableStateOf(true) }
    // Bumped by anything done on the controls, so they stay up a while longer.
    var poke by remember { mutableStateOf(0) }
    LaunchedEffect(controls, Playback.isPlaying, poke) {
        if (controls && Playback.isPlaying) {
            kotlinx.coroutines.delay(3500)
            controls = false
        }
    }
    // Double-tap jumps: the tap before, and a run of jumps on one side.
    var lastTapAt by remember { mutableStateOf(0L) }
    var lastTapRight by remember { mutableStateOf(false) }
    var streakRight by remember { mutableStateOf<Boolean?>(null) }
    var streakTotal by remember { mutableStateOf(0) }
    var streakBase by remember { mutableStateOf(0L) }
    var streakUntil by remember { mutableStateOf(0L) }
    var pending by remember { mutableStateOf<kotlinx.coroutines.Job?>(null) }
    fun step() {
        streakTotal += 10
        streakUntil = System.currentTimeMillis() + 800
        val by = streakTotal * 1000L
        Playback.seek(if (streakRight == true) streakBase + by else (streakBase - by).coerceAtLeast(0))
        val total = streakTotal
        scope.launch {
            kotlinx.coroutines.delay(850)
            if (streakTotal == total) streakRight = null
        }
    }
    fun jump(by: Long) {
        Playback.seek((Playback.exactPosition() + by).coerceAtLeast(0))
        poke++
    }
    BoxWithConstraints(
        (if (fullScreen) Modifier.fillMaxSize() else Modifier.fillMaxWidth().aspectRatio(16f / 9f)).background(Color.Black),
        contentAlignment = Alignment.Center,
    ) {
        val w = if (fullScreen) minOf(maxWidth, maxHeight * 16f / 9f) else maxWidth
        EpisodeVideoView(t, w, fullScreen = fullScreen, buttons = false) {}
        // Taps and swipes anywhere on it.
        Box(
            Modifier.fillMaxSize().pointerInput(t.id) {
                // Swipe down: back to browsing (the video floats over the app), or out of full screen.
                var pulled = 0f
                detectVerticalDragGestures(
                    onDragStart = { pulled = 0f },
                    onDragEnd = {
                        if (pulled > 120.dp.toPx()) {
                            if (onClose != null) onClose() else if (Nav.top is Screen.YTWatch) Nav.back()
                        }
                    },
                ) { _, dy -> pulled += dy }
            }.pointerInput(t.id) {
                detectTapGestures(onTap = { o ->
                    val right = o.x > size.width / 2
                    val now = System.currentTimeMillis()
                    if (streakRight == right && now < streakUntil) {
                        step()
                    } else if (lastTapRight == right && now - lastTapAt < 300) {
                        // Two quick taps on one side: jump 10 s that way (the first tap does nothing).
                        pending?.cancel()
                        lastTapAt = 0
                        streakRight = right
                        streakTotal = 0
                        streakBase = Playback.exactPosition()
                        step()
                    } else {
                        lastTapAt = now
                        lastTapRight = right
                        pending?.cancel()
                        pending = scope.launch {
                            kotlinx.coroutines.delay(300)
                            controls = !controls
                        }
                    }
                })
            },
        )
        streakRight?.let { right ->
            // "+30 s" on the side being tapped.
            Box(Modifier.fillMaxSize(), contentAlignment = if (right) Alignment.CenterEnd else Alignment.CenterStart) {
                Column(
                    Modifier.fillMaxHeight().fillMaxWidth(0.32f).clip(RoundedCornerShape(50)).background(Color.White.copy(alpha = 0.12f)),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.Center,
                ) {
                    Icon(if (right) Icons.Filled.FastForward else Icons.Filled.FastRewind, null, tint = Color.White, modifier = Modifier.size(22.dp))
                    Text((if (right) "+" else "−") + streakTotal + " s", color = Color.White, fontSize = 14.sp, fontWeight = FontWeight.Bold)
                }
            }
        }
        if (controls) {
            Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.5f)))
            // Previous, play/pause, next (double-tap a side still jumps 10 s).
            Row(Modifier.align(Alignment.Center), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(if (fullScreen) 96.dp else 64.dp)) {
                PlainIcon(Icons.Filled.SkipPrevious, "Previous", if (fullScreen) 36.dp else 32.dp) { Playback.previous(); poke++ }
                PlainIcon(if (Playback.isPlaying) Icons.Filled.Pause else Icons.Filled.PlayArrow, if (Playback.isPlaying) "Pause" else "Play", if (fullScreen) 58.dp else 52.dp) {
                    Playback.toggle()
                    poke++
                }
                PlainIcon(Icons.Filled.SkipNext, "Next", if (fullScreen) 36.dp else 32.dp) { Playback.next(); poke++ }
            }
            // Top: minimise (or close full screen) on the left; picture-in-picture and quality on the right.
            Row(
                Modifier.align(Alignment.TopCenter).fillMaxWidth().padding(horizontal = if (fullScreen) 24.dp else 10.dp, vertical = if (fullScreen) 14.dp else 6.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                PlainIcon(if (onClose != null) Icons.Filled.Close else Icons.Filled.KeyboardArrowDown, if (onClose != null) "Close full screen" else "Minimise", 30.dp) {
                    if (onClose != null) onClose() else if (Nav.top is Screen.YTWatch) Nav.back()
                }
                Spacer(Modifier.weight(1f))
                RTAutoplaySwitch()
                Spacer(Modifier.width(12.dp))
                val ctx = LocalContext.current
                if (pipSupported(ctx)) {
                    PlainIcon(Icons.Filled.PictureInPictureAlt, "Picture in picture", 24.dp) { enterSystemPiP(ctx) }
                    Spacer(Modifier.width(14.dp))
                }
                if (YTWeb.active && Playback.current?.id == t.id) YTSettingsButton() else VideoQualityButton(t)
            }
            // Bottom: the time and full screen, then the scrubber.
            Column(
                Modifier.align(Alignment.BottomCenter).fillMaxWidth()
                    .padding(horizontal = if (fullScreen) 28.dp else 14.dp).padding(bottom = if (fullScreen) 14.dp else 4.dp),
            ) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(
                        androidx.compose.ui.text.buildAnnotatedString {
                            pushStyle(androidx.compose.ui.text.SpanStyle(fontWeight = FontWeight.SemiBold))
                            append(rtTime(Playback.position / 1000.0))
                            pop()
                            pushStyle(androidx.compose.ui.text.SpanStyle(color = Color(0xFFCCCCCC)))
                            append(" / " + rtTime(Playback.duration / 1000.0))
                            pop()
                        },
                        style = RT.style(if (fullScreen) 15.sp else 13.sp),
                        modifier = Modifier.weight(1f),
                    )
                    PlainIcon(if (onClose != null) Icons.Filled.FullscreenExit else Icons.Filled.Fullscreen, if (onClose != null) "Exit full screen" else "Full screen", 26.dp) {
                        if (onClose != null) onClose() else openVideoFullScreen(context)
                    }
                }
                Timeline(onUse = { poke++ })
            }
        } else {
            // A thin line along the bottom while the controls are hidden.
            Box(Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(3.dp)) { Timeline(thin = true) }
        }
    }
}

@Composable
private fun PlainIcon(icon: androidx.compose.ui.graphics.vector.ImageVector, label: String, size: androidx.compose.ui.unit.Dp, onClick: () -> Unit) {
    Box(Modifier.size(maxOf(size + 8.dp, 40.dp)).clip(CircleShape).clickable(onClick = onClick), contentAlignment = Alignment.Center) {
        Icon(icon, contentDescription = label, tint = Color.White, modifier = Modifier.size(size))
    }
}

/** Full screen for videos from the YouTube viewer: the same controls, sideways, X at the top right. */
@Composable
fun YTFullScreen(t: Track) {
    val context = LocalContext.current
    val onClose = { closeVideoFullScreen(context) }
    androidx.compose.ui.window.Dialog(
        onDismissRequest = onClose,
        properties = androidx.compose.ui.window.DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false),
    ) {
        YTPlayer(t, fullScreen = true, onClose = onClose)
    }
}

@Composable
private fun RoundIcon(icon: androidx.compose.ui.graphics.vector.ImageVector, label: String, size: androidx.compose.ui.unit.Dp, onClick: () -> Unit) {
    Box(Modifier.size(size).clip(CircleShape).background(Color.Black.copy(alpha = 0.45f)).clickable(onClick = onClick), contentAlignment = Alignment.Center) {
        Icon(icon, contentDescription = label, tint = Color.White, modifier = Modifier.size(size * 0.55f))
    }
}

/** The SponsorBlock extension's colors, so the parts look the same everywhere. */
fun segmentColor(category: String): Color = when (category) {
    "sponsor" -> Color(0xFF00D400)
    "selfpromo" -> Color(0xFFFFFF00)
    "interaction" -> Color(0xFFCC00FF)
    "intro" -> Color(0xFF00FFFF)
    "outro" -> Color(0xFF0202ED)
    "preview" -> Color(0xFF008FD6)
    else -> Color(0xFFFF9900)
}

/** The timeline: played part, SponsorBlock's parts on top, drag or tap to jump. */
@Composable
private fun Timeline(thin: Boolean = false, onUse: () -> Unit = {}) {
    val duration = Playback.duration.coerceAtLeast(1)
    var drag by remember { mutableStateOf<Float?>(null) }
    val fraction = drag ?: (Playback.position.toFloat() / duration).coerceIn(0f, 1f)
    val segments = if (Skipping.sponsors) Skipping.shown else emptyList()
    val videoId = Playback.current?.id
    // Its frames are fetched as the video opens, ready for the first scrub.
    if (!thin && videoId != null) LaunchedEffect(videoId) { StoryboardCache.load(videoId) }
    // Held still for a moment while scrubbing: the video itself jumps there (the exact frame).
    LaunchedEffect(drag) {
        val f = drag ?: return@LaunchedEffect
        kotlinx.coroutines.delay(250)
        Playback.seek((f * duration).toLong())
    }
    var barWidth by remember { mutableStateOf(0) }
    val d = drag
    if (!thin && d != null && videoId != null && barWidth > 0) {
        val density = androidx.compose.ui.platform.LocalDensity.current
        val pw = with(density) { (if (videoFullScreen) 200.dp else 160.dp).roundToPx() }
        val x = (barWidth * d - pw / 2f).coerceIn(0f, (barWidth - pw).coerceAtLeast(0).toFloat()).toInt()
        androidx.compose.ui.window.Popup(
            alignment = Alignment.TopStart,
            offset = IntOffset(x, -with(density) { (if (videoFullScreen) 128.dp else 104.dp).roundToPx() }),
        ) { ScrubPreview(videoId, (d * duration).toLong(), duration, if (videoFullScreen) 200.dp else 160.dp) }
    }
    Canvas(
        Modifier.fillMaxWidth().height(if (thin) 3.dp else 22.dp)
            .onSizeChanged { barWidth = it.width }
            .then(
            if (thin) Modifier else Modifier
                .pointerInput(duration) { detectTapGestures { o -> Playback.seek((o.x / size.width * duration).toLong()); onUse() } }
                .pointerInput(duration) {
                    detectHorizontalDragGestures(
                        onDragStart = { o -> drag = (o.x / size.width).coerceIn(0f, 1f); onUse() },
                        onDragEnd = { drag?.let { Playback.seek((it * duration).toLong()) }; drag = null; onUse() },
                        onDragCancel = { drag = null },
                    ) { change, _ -> drag = (change.position.x / size.width).coerceIn(0f, 1f) }
                },
        ),
    ) {
        val h = if (thin) size.height else 3.dp.toPx()
        val y = (size.height - h) / 2
        drawRoundRect(Color.White.copy(alpha = 0.3f), Offset(0f, y), Size(size.width, h), CornerRadius(h / 2))
        drawRoundRect(RT.red, Offset(0f, y), Size(size.width * fraction, h), CornerRadius(h / 2))
        val secs = duration / 1000f
        for (s in segments) {
            val x0 = (s.start.toFloat() / secs).coerceIn(0f, 1f) * size.width
            val x1 = (s.end.toFloat() / secs).coerceIn(0f, 1f) * size.width
            drawRect(segmentColor(s.category).copy(alpha = 0.9f), Offset(x0, y), Size((x1 - x0).coerceAtLeast(2f), h))
        }
        if (!thin) drawCircle(RT.red, radius = 6.5.dp.toPx(), center = Offset(size.width * fraction, size.height / 2))
    }
}

/** The frame at a moment of the video (from YouTube's storyboard), above the timeline while scrubbing. */
@Composable
private fun ScrubPreview(videoId: String, ms: Long, durationMs: Long, width: androidx.compose.ui.unit.Dp) {
    val board = StoryboardCache.boards[videoId]
    val ratio = board?.let { it.height.toFloat() / it.width } ?: (9f / 16f)
    var image by remember(videoId) { mutableStateOf<androidx.compose.ui.graphics.ImageBitmap?>(null) }
    val frame = board?.frame(ms, durationMs)
    val context = LocalContext.current
    LaunchedEffect(frame) {
        val f = frame ?: return@LaunchedEffect
        val b = board ?: return@LaunchedEffect
        val sheet = StoryboardCache.sheet(context, f.first) ?: return@LaunchedEffect
        // Kept until the next one is ready (no flicker while moving).
        runCatching {
            val w = b.width.coerceAtMost(sheet.width - f.second)
            val h = b.height.coerceAtMost(sheet.height - f.third)
            if (w > 0 && h > 0) image = android.graphics.Bitmap.createBitmap(sheet, f.second, f.third, w, h).asImageBitmap()
        }
    }
    Box(
        Modifier.width(width).height(width * ratio)
            .clip(RoundedCornerShape(8.dp))
            .background(Color.Black.copy(alpha = 0.7f))
            .border(1.5.dp, Color.White, RoundedCornerShape(8.dp)),
    ) {
        image?.let { androidx.compose.foundation.Image(it, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop) }
        val secs = ms / 1000
        Text(
            if (secs >= 3600) "%d:%02d:%02d".format(secs / 3600, secs % 3600 / 60, secs % 60) else "%d:%02d".format(secs / 60, secs % 60),
            style = RT.style(13.sp, FontWeight.Bold).copy(shadow = androidx.compose.ui.graphics.Shadow(Color.Black, blurRadius = 6f)),
            color = Color.White,
            modifier = Modifier.align(Alignment.BottomCenter).padding(bottom = 4.dp),
        )
    }
}

/** Storyboards and their sheets, kept while the app runs. */
private object StoryboardCache {
    /** Asked for (null inside: YouTube has none). */
    val boards = androidx.compose.runtime.mutableStateMapOf<String, YTStoryboard?>()
    private val asked = mutableSetOf<String>()
    private val sheets = object : LinkedHashMap<String, android.graphics.Bitmap>(32, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, android.graphics.Bitmap>?) = size > 24
    }

    suspend fun load(id: String) {
        if (!asked.add(id)) return
        val b = YTViewer.storyboard(id)
        if (b == null) { asked.remove(id); return }
        boards[id] = b
    }

    suspend fun sheet(context: android.content.Context, url: String): android.graphics.Bitmap? {
        sheets[url]?.let { return it }
        val result = coil.Coil.imageLoader(context).execute(
            coil.request.ImageRequest.Builder(context).data(url).allowHardware(false).build()
        )
        val bmp = (result.drawable as? android.graphics.drawable.BitmapDrawable)?.bitmap ?: return null
        sheets[url] = bmp
        return bmp
    }
}

// MARK: Comments

@Composable
private fun Comments(videoId: String, start: String?) {
    val scope = rememberCoroutineScope()
    var newest by remember(videoId) { mutableStateOf(false) }
    var newestToken by remember(videoId) { mutableStateOf<String?>(null) }
    var postParams by remember(videoId) { mutableStateOf<String?>(null) }
    var list by remember(videoId) { mutableStateOf<List<YTComment>?>(null) }
    var more by remember(videoId) { mutableStateOf<String?>(null) }
    var error by remember(videoId) { mutableStateOf<String?>(null) }
    var draft by remember(videoId) { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    val token = if (newest) newestToken else start
    LaunchedEffect(token) {
        if (token == null) {
            list = if (start == null) emptyList() else null
            return@LaunchedEffect
        }
        list = null
        runCatching { YTViewer.comments(token) }
            .onSuccess { p ->
                list = p.comments
                more = p.more
                if (p.newest != null) newestToken = p.newest
                if (p.postParams != null) postParams = p.postParams
            }
            .onFailure { error = it.message; list = emptyList() }
    }
    Column(Modifier.padding(horizontal = RT.margin), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            RTPill("Top", !newest) { newest = false }
            if (newestToken != null) RTPill("Newest", newest) { newest = true }
        }
        if (postParams != null) {
            OutlinedTextField(
                value = draft, onValueChange = { draft = it.take(10_000) }, placeholder = { Text("Add a comment…") },
                modifier = Modifier.fillMaxWidth(), maxLines = 4,
                trailingIcon = {
                    if (draft.isNotBlank()) IconButton(enabled = !busy, onClick = {
                        val text = draft.trim()
                        busy = true
                        scope.launch {
                            runCatching { YTViewer.postComment(postParams!!, text) }
                                .onSuccess {
                                    val a = YTViewer.account
                                    list = listOf(YTComment("mine-${System.currentTimeMillis()}", a?.handle?.ifEmpty { null } ?: a?.name ?: "You", a?.avatar, a?.channelId, text, "just now", "", 0, false, false)) + list.orEmpty()
                                    draft = ""
                                }
                                .onFailure { com.lordxhobo.drift.social.Jam.notice = it.message }
                            busy = false
                        }
                    }) { Icon(Icons.AutoMirrored.Filled.Send, contentDescription = "Comment", tint = RT.red) }
                },
            )
        }
        val l = list
        when {
            l == null -> Spinning()
            l.isEmpty() -> Text(error ?: "No comments.", style = RT.style(13.sp, color = RT.grey))
            else -> l.forEach { c -> CommentRow(c) }
        }
        val next = more
        if (next != null && !l.isNullOrEmpty()) {
            RTPill("More comments", false) {
                scope.launch {
                    runCatching { YTViewer.comments(next) }.onSuccess { p ->
                        list = list.orEmpty() + p.comments
                        more = p.more
                    }
                }
            }
        }
    }
}

@Composable
private fun CommentRow(c: YTComment, isReply: Boolean = false) {
    val scope = rememberCoroutineScope()
    var open by remember(c.id) { mutableStateOf(false) }
    var replies by remember(c.id) { mutableStateOf<List<YTComment>?>(null) }
    var more by remember(c.id) { mutableStateOf<String?>(null) }
    var loading by remember(c.id) { mutableStateOf(false) }
    fun load(token: String) {
        loading = true
        scope.launch {
            runCatching { YTViewer.comments(token) }.onSuccess { p ->
                replies = replies.orEmpty() + p.comments
                more = p.more
            }
            loading = false
        }
    }
    Row {
        RTAvatar(c.authorAvatar, c.author, if (isReply) 24.dp else 32.dp)
        Spacer(Modifier.width(10.dp))
        Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                if (c.pinned) Text("Pinned", style = RT.style(11.sp, FontWeight.Bold, RT.grey))
                Text(
                    c.author, style = RT.style(12.sp, FontWeight.Bold),
                    modifier = Modifier.then(if (c.byCreator) Modifier.clip(RoundedCornerShape(10.dp)).background(RT.button).padding(horizontal = 6.dp, vertical = 1.dp) else Modifier)
                        .clickable(enabled = c.authorChannelId != null) { c.authorChannelId?.let { Nav.open(Screen.YTChannel(it)) } },
                )
                Text(c.published, style = RT.style(11.sp, color = RT.grey))
            }
            Text(c.text, style = RT.style(14.sp, lineHeight = 19.sp))
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Icon(Icons.Filled.ThumbUp, contentDescription = null, tint = RT.grey, modifier = Modifier.size(12.dp))
                Text(c.likes, style = RT.style(11.sp, color = RT.grey))
            }
            val token = c.repliesToken
            if (!isReply && c.replies > 0 && token != null) {
                Row(
                    Modifier.clickable {
                        open = !open
                        if (open && replies == null) load(token)
                    }.padding(vertical = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(if (open) Icons.Filled.KeyboardArrowUp else Icons.Filled.KeyboardArrowDown, null, tint = RT.red, modifier = Modifier.size(18.dp))
                    Text(if (open) "Hide replies" else if (c.replies == 1) "1 reply" else "${c.replies} replies", style = RT.style(13.sp, FontWeight.SemiBold, RT.red))
                }
            }
            if (open) {
                Column(Modifier.padding(top = 6.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    replies?.forEach { CommentRow(it, isReply = true) }
                    val next = more
                    if (loading) CircularProgressIndicator(color = RT.red, modifier = Modifier.size(20.dp), strokeWidth = 2.dp)
                    else if (next != null) Text("More replies", style = RT.style(13.sp, FontWeight.SemiBold, RT.red), modifier = Modifier.clickable { load(next) })
                }
            }
        }
    }
}

// The floating video

/**
 * The video playing, floating over the app while its watch page isn't open (swiped down, or another page
 * opened over it), like YouTube's mini player: drag it anywhere, pinch it or drag its corner to resize (from
 * half the screen's width to all of it), tap it to go back to the video, X to stop it.
 */
@Composable
fun YTPictureInPicture() {
    val t = Playback.current
    if (!YTViewer.on || t == null || t.watch != true || UiState.showPlayer || Nav.top == Screen.YTWatch(t.id)) return
    BoxWithConstraints(Modifier.fillMaxSize().statusBarsPadding().navigationBarsPadding().padding(bottom = 64.dp)) {
        val density = androidx.compose.ui.platform.LocalDensity.current
        val margin = with(density) { 10.dp.toPx() }
        val screenW = with(density) { maxWidth.toPx() }
        val screenH = with(density) { maxHeight.toPx() }
        val minW = screenW * 0.5f
        val maxW = screenW - margin * 2
        var w by remember { mutableStateOf(screenW * 0.62f) }
        val h = w * 9f / 16f
        // Its top-left corner (starts at the bottom right).
        var x by remember { mutableStateOf(Float.NaN) }
        var y by remember { mutableStateOf(Float.NaN) }
        fun clamp() {
            w = w.coerceIn(minW, maxW)
            val hh = w * 9f / 16f
            if (x.isNaN()) x = screenW - margin - w
            if (y.isNaN()) y = screenH - margin - hh
            x = x.coerceIn(margin, (screenW - margin - w).coerceAtLeast(margin))
            y = y.coerceIn(margin, (screenH - margin - hh).coerceAtLeast(margin))
        }
        clamp()
        val snapScope = rememberCoroutineScope()
        // Let go: it glides to the nearest corner.
        fun snap() {
            val hh = w * 9f / 16f
            val tx = if (x + w / 2 > screenW / 2) screenW - margin - w else margin
            val ty = if (y + hh / 2 > screenH / 2) screenH - margin - hh else margin
            snapScope.launch { androidx.compose.animation.core.animate(x, tx, animationSpec = androidx.compose.animation.core.spring(dampingRatio = 0.8f, stiffness = 500f)) { v, _ -> x = v } }
            snapScope.launch { androidx.compose.animation.core.animate(y, ty, animationSpec = androidx.compose.animation.core.spring(dampingRatio = 0.8f, stiffness = 500f)) { v, _ -> y = v } }
        }
        Box(
            Modifier
                .offset { IntOffset(x.toInt(), y.toInt()) }
                .size(with(density) { w.toDp() }, with(density) { h.toDp() })
                .shadow(14.dp, RoundedCornerShape(12.dp))
                .clip(RoundedCornerShape(12.dp))
                .background(Color.Black)
                .pointerInput(Unit) {
                    detectTransformGestures { centroid, pan, zoom, _ ->
                        val oldW = w
                        w = (w * zoom).coerceIn(minW, maxW)
                        // Grow around the fingers.
                        x += pan.x - (w - oldW) * (centroid.x / oldW)
                        y += pan.y - (w - oldW) * 9f / 16f * (centroid.y / (oldW * 9f / 16f))
                        clamp()
                    }
                }
                .pointerInput(t.id) { detectTapGestures(onTap = { Nav.open(Screen.YTWatch(t.id)) }) }
                .pointerInput(Unit) {
                    awaitEachGesture {
                        awaitFirstDown(requireUnconsumed = false)
                        do {
                            val e = awaitPointerEvent(androidx.compose.ui.input.pointer.PointerEventPass.Final)
                        } while (e.changes.any { it.pressed })
                        snap()
                    }
                },
        ) {
            PiPVideo()
            // Until the picture is there: its thumbnail (not a black box).
            val web = com.lordxhobo.drift.playback.YTWeb
            if (Playback.isBuffering || !(if (web.active) web.ready && !web.ad else EpisodeVideo.ready)) {
                AsyncImage(model = t.artwork(480), contentDescription = null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize().alpha(0.6f))
            }
            if (Playback.isBuffering) CircularProgressIndicator(color = Color.White, strokeWidth = 2.dp, modifier = Modifier.align(Alignment.Center).size(26.dp))
            // Drag the corner to make it bigger or smaller.
            Box(
                Modifier.align(Alignment.TopStart).padding(6.dp).size(30.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.6f))
                    .pointerInput(Unit) {
                        detectDragGestures { change, drag ->
                            change.consume()
                            val oldW = w
                            w = (w - (drag.x + drag.y) / 2f).coerceIn(minW, maxW)
                            // The other corner stays put.
                            x -= w - oldW
                            y -= (w - oldW) * 9f / 16f
                            clamp()
                        }
                    },
                contentAlignment = Alignment.Center,
            ) { Icon(Icons.Filled.OpenInFull, "Resize", tint = Color.White, modifier = Modifier.size(16.dp)) }
            Box(
                Modifier.align(Alignment.TopEnd).padding(6.dp).size(30.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.6f))
                    .clickable { Playback.close() },
                contentAlignment = Alignment.Center,
            ) { Icon(Icons.Filled.Close, "Close video", tint = Color.White, modifier = Modifier.size(18.dp)) }
            Box(
                Modifier.align(Alignment.BottomStart).padding(6.dp).size(32.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.6f))
                    .clickable { Playback.toggle() },
                contentAlignment = Alignment.Center,
            ) {
                Icon(if (Playback.isPlaying) Icons.Filled.Pause else Icons.Filled.PlayArrow, if (Playback.isPlaying) "Pause" else "Play", tint = Color.White, modifier = Modifier.size(18.dp))
            }
            val progress = if (Playback.duration > 0) (Playback.position.toFloat() / Playback.duration).coerceIn(0f, 1f) else 0f
            Box(Modifier.align(Alignment.BottomStart).fillMaxWidth(progress).height(2.dp).background(YTRed))
        }
    }
}

/** The picture itself (the same player as the watch page, so nothing loads twice). */
@Composable
internal fun PiPVideo() {
    if (com.lordxhobo.drift.playback.YTWeb.active) {
        YTWebVideo()
        return
    }
    val context = LocalContext.current
    val view = remember { android.view.TextureView(context) }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    DisposableEffect(view, lifecycle) {
        val watcher = LifecycleEventObserver { _, e ->
            when (e) {
                Lifecycle.Event.ON_START -> EpisodeVideo.attach(view)
                Lifecycle.Event.ON_STOP -> EpisodeVideo.detach(view)
                else -> {}
            }
        }
        if (lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) EpisodeVideo.attach(view)
        lifecycle.addObserver(watcher)
        onDispose {
            lifecycle.removeObserver(watcher)
            EpisodeVideo.detach(view)
        }
    }
    AndroidView(factory = { view }, modifier = Modifier.fillMaxSize())
}


/** The video's settings, like YouTube's gear: quality, captions (a language, a translation, or off) and speed. */
@Composable
private fun YTSettingsButton() {
    var page by remember { mutableStateOf<String?>(null) }
    val c = YTWeb.captions
    LaunchedEffect(page) { if (page != null && (c == null || c.tracks.isEmpty())) YTWeb.readCaptions() }
    fun check(on: Boolean, label: String) = if (on) "✓  $label" else label
    fun speedName(s: Float) = if (s == 1f) "Normal" else (if (s == s.toInt().toFloat()) "${s.toInt()}×" else "${s}×")
    val captionName = when {
        c == null || c.current.isEmpty() -> "Off"
        c.translated.isNotEmpty() -> c.translations.firstOrNull { it.first == c.translated }?.second ?: c.translated
        else -> c.tracks.firstOrNull { it.code == c.current }?.name ?: c.current
    }
    Box {
        PlainIcon(Icons.Filled.Settings, "Video settings", 22.dp) { page = "main" }
        DropdownMenu(expanded = page != null, onDismissRequest = { page = null }) {
            when (page) {
                "quality" -> {
                    val offered = YTWeb.heights.ifEmpty { listOf(360, 480, 720, 1080) }
                    for (h in offered.reversed()) {
                        DropdownMenuItem(text = { Text(check(h == YTWeb.height, "${h}p")) }, onClick = { page = null; YTWeb.choose(h) })
                    }
                }
                "speed" -> for (sp in listOf(0.25f, 0.5f, 0.75f, 1f, 1.25f, 1.5f, 1.75f, 2f)) {
                    DropdownMenuItem(text = { Text(check(sp == YTWeb.videoSpeed, speedName(sp))) }, onClick = { page = null; YTWeb.changeVideoSpeed(sp) })
                }
                "captions" -> {
                    DropdownMenuItem(text = { Text(check(c == null || c.current.isEmpty(), "Off")) }, onClick = { page = null; YTWeb.setCaptions(null) })
                    if (c != null && c.tracks.isNotEmpty()) {
                        for (tr in c.tracks) {
                            val name = if (tr.kind == "asr") "${tr.name} (auto-generated)" else tr.name
                            DropdownMenuItem(text = { Text(check(c.current == tr.code && c.translated.isEmpty(), name)) }, onClick = { page = null; YTWeb.setCaptions(tr) })
                        }
                        if (c.translations.isNotEmpty()) DropdownMenuItem(text = { Text("Auto-translate  ›") }, onClick = { page = "translate" })
                    } else {
                        DropdownMenuItem(text = { Text(if (c == null) "Looking for captions…" else "No captions for this video") }, onClick = { YTWeb.readCaptions() }, enabled = c != null)
                    }
                }
                "translate" -> if (c != null) {
                    val source = c.tracks.firstOrNull { it.code == c.current } ?: c.tracks.firstOrNull { it.kind != "asr" } ?: c.tracks.firstOrNull()
                    for ((code, name) in c.translations) {
                        DropdownMenuItem(text = { Text(check(c.translated == code, name)) }, onClick = { page = null; YTWeb.setCaptions(source, code) })
                    }
                }
                else -> {
                    DropdownMenuItem(text = { Text("Quality · ${YTWeb.height?.let { "${it}p" } ?: "Auto"}  ›") }, onClick = { page = "quality" })
                    DropdownMenuItem(text = { Text("Captions · $captionName  ›") }, onClick = { page = "captions" })
                    DropdownMenuItem(text = { Text("Playback speed · ${speedName(YTWeb.videoSpeed)}  ›") }, onClick = { page = "speed" })
                }
            }
        }
    }
}
