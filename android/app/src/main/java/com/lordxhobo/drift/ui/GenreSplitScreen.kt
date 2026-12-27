package com.lordxhobo.drift.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.UnfoldMore
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import com.lordxhobo.drift.data.BroadGenre
import com.lordxhobo.drift.data.GenreSplit
import com.lordxhobo.drift.data.Library
import com.lordxhobo.drift.data.Track

/**
 * Split by genre: looks each song up, then a review where songs can move between genres or be left out,
 * then genre playlists in the Genres folder (an earlier split's playlists are updated; nothing else changes).
 * `id` null: Liked songs.
 */
@Composable
fun GenreSplitScreen(id: String?) {
    val context = LocalContext.current
    val source = id?.let { Library.playlist(it)?.name } ?: "Liked songs"
    val tracks = remember(id) { (id?.let { Library.playlist(it)?.tracks } ?: Library.liked).filter { it.podcast != true }.distinctBy { it.id } }
    /** Each song's genre (not in here: left out). */
    val assigned = remember(id) { mutableStateMapOf<String, BroadGenre>() }
    var reviewing by remember(id) { mutableStateOf(false) }
    var made by remember(id) { mutableStateOf<Int?>(null) }

    LaunchedEffect(id) {
        GenreSplit.lookUp(context, tracks)
        tracks.forEach { t -> GenreSplit.verdicts[t.id]?.winner?.let { assigned[t.id] = it } }
        reviewing = true
    }

    Column(Modifier.fillMaxSize()) {
        BackBar("Split by genre")
        when {
            made != null -> Done(source, made ?: 0)
            !reviewing -> Looking()
            else -> {
                val existing = remember(made, source) { GenreSplit.existing(source) }
                val groups = BroadGenre.entries
                    .map { g -> g to tracks.filter { assigned[it.id] == g } }
                    .filter { it.second.isNotEmpty() }
                    .sortedByDescending { it.second.size }
                val leftOut = tracks.filter { assigned[it.id] == null }
                LazyColumn(Modifier.weight(1f), contentPadding = PaddingValues(bottom = 16.dp)) {
                    item {
                        Text(
                            "Check the genres, move songs with their menu, or leave them out. The playlists go in your " +
                                "${GenreSplit.FOLDER} folder; your other playlists aren't changed.",
                            color = DriftColors.muted, fontSize = 13.sp,
                            modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
                        )
                    }
                    for ((g, list) in groups) {
                        item(key = "h-${g.name}") {
                            GroupHeader("${g.label} · ${list.size}", if (existing[g] != null) "updates" else null) {
                                list.forEach { assigned.remove(it.id) }
                            }
                        }
                        items(list, key = { "${g.name}-${it.id}" }) { t -> GenreRow(t, assigned[t.id]) { assigned.pick(t.id, it) } }
                    }
                    if (leftOut.isNotEmpty()) {
                        item(key = "h-out") { GroupHeader("Left out · ${leftOut.size}", null, null) }
                        items(leftOut, key = { "out-${it.id}" }) { t -> GenreRow(t, null) { assigned.pick(t.id, it) } }
                    }
                }
                val updates = groups.count { existing[it.first] != null }
                val creates = groups.size - updates
                fun n(k: Int) = if (k == 1) "1 playlist" else "$k playlists"
                val label = when {
                    groups.isEmpty() -> "Nothing to make"
                    updates == 0 -> "Create ${n(creates)}"
                    creates == 0 -> "Update ${n(updates)}"
                    else -> "Create $creates, update $updates"
                }
                Box(
                    Modifier.fillMaxWidth().navigationBarsPadding().padding(horizontal = 16.dp, vertical = 10.dp)
                        .height(50.dp).clip(RoundedCornerShape(25.dp))
                        .background(if (groups.isEmpty()) DriftColors.accent.copy(alpha = 0.4f) else DriftColors.accent)
                        .clickable(enabled = groups.isNotEmpty()) { made = GenreSplit.save(source, groups.toMap()) },
                    contentAlignment = Alignment.Center,
                ) { Text(label, color = DriftColors.onAccent, fontWeight = FontWeight.Bold, fontSize = 16.sp) }
            }
        }
    }
}

private fun MutableMap<String, BroadGenre>.pick(id: String, g: BroadGenre?) {
    if (g == null) remove(id) else put(id, g)
}

@Composable
private fun Looking() {
    Column(
        Modifier.fillMaxSize().padding(24.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        LinearProgressIndicator(
            progress = { if (GenreSplit.total > 0) GenreSplit.processed.toFloat() / GenreSplit.total else 0f },
            color = DriftColors.accent, trackColor = DriftColors.surface2, modifier = Modifier.width(240.dp),
        )
        Spacer(Modifier.height(14.dp))
        Text("Looking up genres · ${GenreSplit.processed} of ${GenreSplit.total}", color = DriftColors.text, fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
        Spacer(Modifier.height(6.dp))
        Text(
            "Each song is checked in Deezer and MusicBrainz. Songs looked up before are instant.",
            color = DriftColors.muted, fontSize = 13.sp, textAlign = TextAlign.Center, modifier = Modifier.width(280.dp),
        )
    }
}

@Composable
private fun GroupHeader(title: String, note: String?, leaveAllOut: (() -> Unit)?) {
    var menu by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 4.dp, top = 14.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(title, color = DriftColors.text, fontWeight = FontWeight.Bold, fontSize = 14.sp)
        if (note != null) Text("  $note", color = DriftColors.muted, fontSize = 12.sp)
        Spacer(Modifier.weight(1f))
        if (leaveAllOut != null) Box {
            IconButton(onClick = { menu = true }) { Icon(Icons.Filled.MoreVert, contentDescription = "Genre options", tint = DriftColors.muted) }
            DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                DropdownMenuItem(text = { Text("Leave all out") }, onClick = { menu = false; leaveAllOut() })
            }
        }
    }
}

@Composable
private fun GenreRow(t: Track, current: BroadGenre?, onPick: (BroadGenre?) -> Unit) {
    var menu by remember { mutableStateOf(false) }
    val v = GenreSplit.verdicts[t.id]
    Box {
        Row(
            Modifier.fillMaxWidth().clickable { menu = true }.padding(horizontal = 16.dp, vertical = 7.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            AsyncImage(
                model = t.artworkURL ?: "https://i.ytimg.com/vi/${t.id}/hqdefault.jpg", contentDescription = null,
                contentScale = ContentScale.Crop, modifier = Modifier.size(44.dp).clip(RoundedCornerShape(5.dp)).background(DriftColors.surface2),
            )
            Spacer(Modifier.width(12.dp))
            Column(Modifier.weight(1f)) {
                Text(t.title, color = DriftColors.text, fontSize = 15.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(t.artist, color = DriftColors.muted, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                when {
                    v != null && v.disputed -> Text(
                        "Deezer: ${v.deezer} · MusicBrainz: ${v.musicBrainz}",
                        color = Color(0xFFF5A524), fontSize = 11.sp, maxLines = 1, overflow = TextOverflow.Ellipsis,
                    )
                    v == null -> Text("Neither source knew this one", color = DriftColors.muted, fontSize = 11.sp)
                }
            }
            Icon(Icons.Filled.UnfoldMore, contentDescription = "Change genre", tint = DriftColors.muted, modifier = Modifier.size(18.dp))
        }
        DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
            BroadGenre.entries.forEach { g ->
                DropdownMenuItem(
                    text = { Text(if (g == current) "✓  ${g.label}" else g.label, fontWeight = if (g == current) FontWeight.Bold else FontWeight.Normal) },
                    onClick = { menu = false; onPick(g) },
                )
            }
            DropdownMenuItem(text = { Text(if (current == null) "✓  Leave out" else "Leave out") }, onClick = { menu = false; onPick(null) })
        }
    }
}

@Composable
private fun Done(source: String, made: Int) {
    Column(
        Modifier.fillMaxSize().padding(24.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        Icon(Icons.Filled.CheckCircle, contentDescription = null, tint = DriftColors.accent, modifier = Modifier.size(56.dp))
        Spacer(Modifier.height(12.dp))
        Text(if (made == 1) "1 genre playlist ready" else "$made genre playlists ready", color = DriftColors.text, fontWeight = FontWeight.Bold, fontSize = 18.sp)
        Spacer(Modifier.height(6.dp))
        Text(
            "They're in your ${GenreSplit.FOLDER} folder, named “$source · Genre”. Split again any time to update them.",
            color = DriftColors.muted, fontSize = 14.sp, textAlign = TextAlign.Center, modifier = Modifier.width(300.dp),
        )
    }
}
