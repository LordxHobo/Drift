package com.lordxhobo.drift.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Home
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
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
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import com.lordxhobo.drift.R
import com.lordxhobo.drift.playback.Downloads
import com.lordxhobo.drift.social.Inbox
import com.lordxhobo.drift.social.Social
import com.lordxhobo.drift.youtube.YTVideo
import com.lordxhobo.drift.youtube.YTViewer
import kotlinx.coroutines.launch
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.foundation.layout.heightIn

/**
 * The YouTube side's own look (the "ReTube" design): Saira lettering, Drift's red, rounded video cards,
 * a header with the play-bars logo, and a pill dock instead of the tab bar.
 */
object RT {
    val bg = Color(0xFF0F0F0F)
    val card = Color(0xFF1C1C1C)
    val button = Color(0xFF262626)
    val field = Color(0xFF242424)
    val dock = Color(0xFF161616)
    val red = Color(0xFFE5383B)
    val outline = Color(0xFFFF0000)
    val grey = Color(0xFFAAAAAA)
    val margin = 16.dp
    val corner = 12.dp

    val saira = FontFamily(
        Font(R.font.saira_regular, FontWeight.Normal),
        Font(R.font.saira_medium, FontWeight.Medium),
        Font(R.font.saira_semibold, FontWeight.SemiBold),
        Font(R.font.saira_bold, FontWeight.Bold),
    )

    fun style(size: TextUnit, weight: FontWeight = FontWeight.Normal, color: Color = Color.White, lineHeight: TextUnit = TextUnit.Unspecified) =
        TextStyle(fontFamily = saira, fontSize = size, fontWeight = weight, color = color, lineHeight = lineHeight)
}

/** Drift's bars, stepped down to the right so they read as a play button. */
@Composable
fun RTLogo(height: Dp = 23.dp) {
    val heights = listOf(520f, 384f, 248f, 120f)
    Canvas(Modifier.size(width = height * (4 * 96f + 3 * 36f) / 520f, height = height)) {
        val s = size.height / 520f
        heights.forEachIndexed { i, h ->
            val x = i * 132f * s
            val y = (size.height - h * s) / 2
            drawRoundRect(RT.red, Offset(x, y), Size(96f * s, h * s), CornerRadius(48f * s))
        }
    }
}

/** The top of the YouTube side's pages: the logo on the left, search on the right. */
@Composable
fun RTHeader() {
    Row(
        Modifier.fillMaxWidth().height(48.dp).padding(start = 20.dp, end = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        RTLogo(23.dp)
        Spacer(Modifier.width(9.dp))
        Text("RETUBE", style = RT.style(19.sp).copy(letterSpacing = 1.2.sp))
        Spacer(Modifier.weight(1f))
        Box(
            Modifier.size(44.dp).clip(CircleShape).clickable { Nav.open(Screen.YTSearch) }.semantics { contentDescription = "Search" },
            contentAlignment = Alignment.Center,
        ) {
            Icon(Icons.Filled.Search, contentDescription = null, tint = Color.White, modifier = Modifier.size(27.dp))
        }
    }
}

/** The dock: Subscriptions, Home and You, in a pill with a red outline. */
@Composable
fun RTDock(modifier: Modifier = Modifier) {
    Row(
        modifier
            .navigationBarsPadding()
            .padding(start = 16.dp, end = 20.dp, bottom = 10.dp)
            .fillMaxWidth()
            .height(58.dp)
            .clip(CircleShape)
            .background(RT.dock)
            .border(0.85.dp, RT.outline, CircleShape),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        DockItem(Tab.YT_SUBS, "Subscriptions") { RTSubscriptionsIcon(Modifier.size(width = 46.dp, height = 40.dp)) }
        DockItem(Tab.YT_HOME, "Home") { Icon(Icons.Filled.Home, contentDescription = null, tint = Color.White, modifier = Modifier.size(42.dp)) }
        DockItem(Tab.YT_LIBRARY, "You") { RTAvatar(YTViewer.account?.avatar, YTViewer.account?.name.orEmpty(), 40.dp) }
    }
}

@Composable
private fun androidx.compose.foundation.layout.RowScope.DockItem(tab: Tab, label: String, icon: @Composable () -> Unit) {
    val on = Nav.tab == tab
    Box(
        Modifier.weight(1f).fillMaxSize().clickable { Nav.select(tab) }.semantics { contentDescription = label },
        contentAlignment = Alignment.Center,
    ) {
        icon()
        if (on) Box(Modifier.align(Alignment.BottomCenter).padding(bottom = 3.dp).size(width = 16.dp, height = 2.dp).clip(CircleShape).background(RT.red))
    }
}

/** A rounded screen with a play button cut out, and two lines above it (videos from your channels). */
@Composable
fun RTSubscriptionsIcon(modifier: Modifier) {
    Canvas(modifier) {
        val w = size.width
        val h = size.height
        drawRoundRect(Color.White, Offset(w * 0.19f, 0f), Size(w * 0.62f, h * 0.05f), CornerRadius(h))
        drawRoundRect(Color.White, Offset(w * 0.1f, h * 0.1f), Size(w * 0.8f, h * 0.05f), CornerRadius(h))
        val top = h * 0.18f
        val p = Path().apply {
            fillType = PathFillType.EvenOdd
            addRoundRect(androidx.compose.ui.geometry.RoundRect(0f, top, w, h, CornerRadius(w * 0.18f)))
            val cx = w * 0.52f
            val cy = (top + h) / 2
            val s = h * 0.2f
            moveTo(cx - s * 0.75f, cy - s)
            lineTo(cx + s, cy)
            lineTo(cx - s * 0.75f, cy + s)
            close()
        }
        drawPath(p, Color.White)
    }
}

/** A channel's (or your) picture, or its first letter while there's none. */
@Composable
fun RTAvatar(url: String?, name: String, size: Dp) {
    Box(Modifier.size(size).clip(CircleShape).background(RT.button), contentAlignment = Alignment.Center) {
        Text(name.take(1).uppercase(), style = RT.style((size.value * 0.42f).sp, FontWeight.SemiBold, RT.grey))
        if (url != null) AsyncImage(model = url, contentDescription = null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
    }
}

fun rtTime(s: Double): String {
    val t = s.toLong()
    val h = t / 3600
    val m = (t % 3600) / 60
    val sec = t % 60
    return if (h > 0) "%d:%02d:%02d".format(h, m, sec) else "%d:%02d".format(m, sec)
}

/** A video's picture: rounded, with its length (or LIVE) in the corner. */
@Composable
fun RTThumb(v: YTVideo, corner: Dp = RT.corner, small: Boolean = false, modifier: Modifier = Modifier) {
    Box(modifier.fillMaxWidth().aspectRatio(16f / 9f).clip(RoundedCornerShape(corner)).background(RT.card)) {
        AsyncImage(model = v.thumbnail, contentDescription = null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
        val d = v.duration
        if (v.live || d != null) {
            Text(
                if (v.live) "LIVE" else rtTime(d ?: 0.0),
                style = RT.style(if (small) 10.sp else 12.sp, FontWeight.Medium),
                modifier = Modifier.align(Alignment.BottomEnd).padding(if (small) 6.dp else 10.dp)
                    .clip(CircleShape).background(if (v.live) RT.red else Color.Black.copy(alpha = 0.6f))
                    .padding(horizontal = if (small) 5.dp else 6.dp),
            )
        }
    }
}

/** Three dots that open a video's menu: Watch later, download, share, send. */
@Composable
fun RTVideoMenu(v: YTVideo) {
    var open by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    Box {
        Column(
            Modifier.width(30.dp).height(36.dp).clickable { open = true }.padding(top = 2.dp).semantics { contentDescription = "More" },
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(2.7.dp),
        ) {
            repeat(3) { Box(Modifier.size(5.dp).clip(CircleShape).background(Color.White)) }
        }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            DropdownMenuItem(text = { Text("Save to Watch later") }, onClick = {
                open = false
                scope.launch {
                    runCatching { YTViewer.watchLater(v.id) }
                        .onSuccess { com.lordxhobo.drift.social.Jam.notice = "Saved to Watch later" }
                        .onFailure { com.lordxhobo.drift.social.Jam.notice = it.message }
                }
            })
            DropdownMenuItem(text = { Text("Download") }, onClick = { open = false; Downloads.download(v.toTrack()) })
            DropdownMenuItem(text = { Text("Share") }, onClick = {
                open = false
                val send = android.content.Intent(android.content.Intent.ACTION_SEND).apply {
                    type = "text/plain"
                    putExtra(android.content.Intent.EXTRA_TEXT, "https://www.youtube.com/watch?v=${v.id}")
                }
                context.startActivity(android.content.Intent.createChooser(send, null))
            })
            DropdownMenuItem(text = { Text("Save to playlist") }, onClick = { open = false; RTSave.video = v.id to v.title })
            val removal = LocalListRemoval.current
            if (removal != null) DropdownMenuItem(text = { Text("Remove from ${removal.title}") }, onClick = { open = false; removal.remove(v.id) })
            if (Social.me != null) DropdownMenuItem(text = { Text("Send to a friend") }, onClick = { open = false; Inbox.sending = v.toTrack() })
        }
    }
}

/** The list a card is in, when a video can be taken out of it (Watch later, Liked videos). */
class ListRemoval(val title: String, val remove: (String) -> Unit)

val LocalListRemoval = androidx.compose.runtime.staticCompositionLocalOf<ListRemoval?> { null }

/** The video being saved to playlists (id, title): the Save dialog shows while it's set. */
object RTSave {
    var video by mutableStateOf<Pair<String, String>?>(null)
}

/** Save to playlists: each of your playlists ticked when the video's in it (tap to add or take out), and a new one. */
@Composable
fun RTSaveDialog() {
    val target = RTSave.video ?: return
    val videoId = target.first
    val scope = rememberCoroutineScope()
    var options by remember(videoId) { mutableStateOf<List<YTViewer.PlaylistOption>?>(null) }
    var error by remember(videoId) { mutableStateOf<String?>(null) }
    var busy by remember(videoId) { mutableStateOf(setOf<String>()) }
    var creating by remember(videoId) { mutableStateOf(false) }
    var title by remember(videoId) { mutableStateOf("") }
    var privacy by remember(videoId) { mutableStateOf("PRIVATE") }
    LaunchedEffect(videoId) {
        runCatching { YTViewer.playlistOptions(videoId) }.onSuccess { options = it }.onFailure { error = it.message ?: "That didn't work." }
    }
    androidx.compose.ui.window.Dialog(onDismissRequest = { RTSave.video = null }) {
        Column(
            Modifier.fillMaxWidth().clip(RoundedCornerShape(RT.corner)).background(RT.card).padding(vertical = 14.dp)
                .heightIn(max = 520.dp),
        ) {
            Text("Save to…", style = RT.style(18.sp, FontWeight.Bold), modifier = Modifier.padding(horizontal = RT.margin, vertical = 6.dp))
            Column(Modifier.weight(1f, fill = false).verticalScroll(androidx.compose.foundation.rememberScrollState())) {
                val list = options
                when {
                    list != null -> list.forEach { p ->
                        Row(
                            Modifier.fillMaxWidth().height(50.dp).clickable(enabled = p.id !in busy) {
                                busy = busy + p.id
                                scope.launch {
                                    runCatching { YTViewer.setSaved(videoId, p.id, !p.saved) }
                                        .onSuccess { options = options?.map { if (it.id == p.id) it.copy(saved = !p.saved) else it } }
                                        .onFailure { error = it.message }
                                    busy = busy - p.id
                                }
                            }.padding(horizontal = RT.margin),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            androidx.compose.material3.Checkbox(
                                checked = p.saved, onCheckedChange = null,
                                colors = androidx.compose.material3.CheckboxDefaults.colors(checkedColor = RT.red, uncheckedColor = RT.grey, checkmarkColor = Color.White),
                            )
                            Spacer(Modifier.width(12.dp))
                            Text(p.title, style = RT.style(15.sp, FontWeight.SemiBold), maxLines = 1, modifier = Modifier.weight(1f))
                            if (p.id in busy) CircularProgressIndicator(color = Color.White, strokeWidth = 2.dp, modifier = Modifier.size(18.dp))
                            else Text(when (p.privacy) { "PUBLIC" -> "Public"; "UNLISTED" -> "Unlisted"; else -> "Private" }, style = RT.style(12.sp, color = RT.grey))
                        }
                    }
                    error != null -> Text(error ?: "", style = RT.style(14.sp, color = RT.grey), modifier = Modifier.padding(RT.margin))
                    else -> Box(Modifier.fillMaxWidth().padding(30.dp), contentAlignment = Alignment.Center) { CircularProgressIndicator(color = RT.red) }
                }
                if (options != null && error != null) Text(error ?: "", style = RT.style(12.sp, color = RT.red), modifier = Modifier.padding(horizontal = RT.margin))
                if (creating) {
                    Column(Modifier.padding(RT.margin), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        androidx.compose.foundation.text.BasicTextField(
                            value = title, onValueChange = { title = it }, singleLine = true,
                            textStyle = RT.style(15.sp), cursorBrush = androidx.compose.ui.graphics.SolidColor(Color.White),
                            modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(RT.corner)).background(RT.field).padding(horizontal = 14.dp, vertical = 12.dp),
                            decorationBox = { inner -> if (title.isEmpty()) Text("Playlist name", style = RT.style(15.sp, color = RT.grey)); inner() },
                        )
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            listOf("PRIVATE" to "Private", "UNLISTED" to "Unlisted", "PUBLIC" to "Public").forEach { (k, label) ->
                                RTPill(label, on = privacy == k) { privacy = k }
                            }
                        }
                        val ok = title.isNotBlank() && "new" !in busy
                        Box(
                            Modifier.fillMaxWidth().height(44.dp).clip(RoundedCornerShape(RT.corner))
                                .background(if (ok) RT.red else RT.red.copy(alpha = 0.4f))
                                .clickable(enabled = ok) {
                                    busy = busy + "new"
                                    scope.launch {
                                        runCatching { YTViewer.createPlaylist(title.trim(), privacy, videoId) }
                                            .onSuccess { RTSave.video = null }
                                            .onFailure { error = it.message }
                                        busy = busy - "new"
                                    }
                                },
                            contentAlignment = Alignment.Center,
                        ) { Text("Create", style = RT.style(15.sp, FontWeight.Bold)) }
                    }
                } else {
                    Row(Modifier.fillMaxWidth().height(50.dp).clickable { creating = true }.padding(horizontal = RT.margin), verticalAlignment = Alignment.CenterVertically) {
                        Icon(androidx.compose.material.icons.Icons.Filled.Add, contentDescription = null, tint = Color.White)
                        Spacer(Modifier.width(14.dp))
                        Text("New playlist", style = RT.style(15.sp, FontWeight.SemiBold))
                    }
                }
            }
        }
    }
}

/** A video in a feed: the picture, then the channel's picture, title, details and a ⋯ menu. */
@Composable
fun RTVideoCard(v: YTVideo, list: List<YTVideo>) {
    val play = { playVideo(v, list.drop(list.indexOf(v) + 1)) }
    Column(Modifier.fillMaxWidth().padding(horizontal = RT.margin).padding(bottom = 24.dp)) {
        RTThumb(v, modifier = Modifier.clickable(onClick = play))
        Row(Modifier.padding(top = 11.dp)) {
            Box(Modifier.clip(CircleShape).clickable(enabled = v.channelId != null) { v.channelId?.let { Nav.open(Screen.YTChannel(it)) } }) {
                RTAvatar(YTViewer.avatarFor(v), v.channel, 33.dp)
            }
            Column(Modifier.weight(1f).padding(start = 7.dp, end = 4.dp).clickable(onClick = play)) {
                Text(v.title, style = RT.style(16.sp, FontWeight.Bold, lineHeight = 20.7.sp), maxLines = 2, overflow = TextOverflow.Ellipsis)
                Text(
                    listOf(v.channel, v.views, v.published).filter { it.isNotEmpty() }.joinToString(" • "),
                    style = RT.style(12.sp, color = RT.grey), maxLines = 1, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.padding(top = 4.dp),
                )
            }
            RTVideoMenu(v)
        }
    }
}

/** A short video tile for sideways rows (History on the You tab). */
@Composable
fun RTSmallTile(v: YTVideo, list: List<YTVideo>) {
    Column(Modifier.width(160.dp).clickable { playVideo(v, list.drop(list.indexOf(v) + 1)) }) {
        RTThumb(v, corner = 10.dp, small = true)
        Text(v.title, style = RT.style(12.sp, FontWeight.SemiBold, lineHeight = 15.sp), maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 8.dp))
        Text(v.channel, style = RT.style(11.sp, color = RT.grey), maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 2.dp))
    }
}

/** A row of options to pick one of (Subscriptions' filters, comment order). */
@Composable
fun RTChips(labels: List<String>, selected: Int, onSelect: (Int) -> Unit, modifier: Modifier = Modifier) {
    Row(modifier.horizontalScroll(rememberScrollState()).padding(horizontal = RT.margin), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        labels.forEachIndexed { i, label -> RTPill(label, selected == i) { onSelect(i) } }
    }
}

@Composable
fun RTPill(label: String, on: Boolean, onClick: () -> Unit) {
    Box(
        Modifier.height(28.dp).widthIn(min = 28.dp).clip(CircleShape).background(if (on) RT.red else RT.button).clickable(onClick = onClick).padding(horizontal = 14.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(label, style = RT.style(12.sp, FontWeight.SemiBold))
    }
}

/** YouTube's autoplay switch on the video: on, the next video starts by itself when this one ends. */
@androidx.compose.runtime.Composable
fun RTAutoplaySwitch() {
    val on = com.lordxhobo.drift.youtube.YTViewer.autoplay
    androidx.compose.foundation.layout.Box(
        androidx.compose.ui.Modifier
            .size(width = 38.dp, height = 30.dp)
            .clickable(
                interactionSource = androidx.compose.runtime.remember { androidx.compose.foundation.interaction.MutableInteractionSource() },
                indication = null,
            ) { com.lordxhobo.drift.youtube.YTViewer.changeAutoplay(!on) },
        contentAlignment = androidx.compose.ui.Alignment.Center,
    ) {
        androidx.compose.foundation.layout.Box(
            androidx.compose.ui.Modifier.size(width = 34.dp, height = 14.dp)
                .clip(androidx.compose.foundation.shape.RoundedCornerShape(7.dp))
                .background(androidx.compose.ui.graphics.Color.White.copy(alpha = if (on) 0.55f else 0.3f))
        )
        androidx.compose.foundation.layout.Box(
            androidx.compose.ui.Modifier
                .align(if (on) androidx.compose.ui.Alignment.CenterEnd else androidx.compose.ui.Alignment.CenterStart)
                .size(20.dp)
                .clip(androidx.compose.foundation.shape.CircleShape)
                .background(if (on) androidx.compose.ui.graphics.Color.White else androidx.compose.ui.graphics.Color(0xFFD9D9D9)),
            contentAlignment = androidx.compose.ui.Alignment.Center,
        ) {
            androidx.compose.material3.Icon(
                if (on) androidx.compose.material.icons.Icons.Filled.PlayArrow else androidx.compose.material.icons.Icons.Filled.Pause,
                contentDescription = if (on) "Autoplay on" else "Autoplay off",
                tint = androidx.compose.ui.graphics.Color.Black,
                modifier = androidx.compose.ui.Modifier.size(13.dp),
            )
        }
    }
}
