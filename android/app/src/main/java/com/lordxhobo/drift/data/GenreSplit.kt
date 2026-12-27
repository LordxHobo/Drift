package com.lordxhobo.drift.data

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.lordxhobo.drift.youtube.HttpDownloader
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.decodeFromString
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Request
import java.io.File
import java.text.Normalizer

/** The broad genres a playlist is split into. */
enum class BroadGenre(val label: String) {
    HIP_HOP("Hip-Hop"), POP("Pop"), ROCK("Rock"), METAL("Metal"), ALTERNATIVE("Alternative"),
    ELECTRONIC("Electronic"), RNB("R&B & Soul"), JAZZ("Jazz"), BLUES("Blues"), CLASSICAL("Classical"),
    COUNTRY("Country"), FOLK("Folk & Acoustic"), LATIN("Latin"), REGGAE("Reggae"), SOUNDTRACK("Soundtrack");

    companion object {
        fun of(label: String?) = entries.firstOrNull { it.label == label }

        /** Whole labels with a fixed meaning (checked first). */
        private val exact = mapOf(
            "rap/hip hop" to listOf(HIP_HOP), "r&b" to listOf(RNB), "rnb" to listOf(RNB), "rhythm and blues" to listOf(RNB),
            "soul & funk" to listOf(RNB), "singer & songwriter" to listOf(FOLK), "films/games" to listOf(SOUNDTRACK),
            "dance" to listOf(ELECTRONIC), "electro" to listOf(ELECTRONIC), "latin music" to listOf(LATIN),
            "kids" to emptyList(), "asian music" to emptyList(),
        )

        /** Words in a label that point at a broad genre (a label can point at more than one: "pop rap"). */
        private val words = listOf(
            HIP_HOP to listOf("hip hop", "hip-hop", "hiphop", "rap", "trap", "drill", "grime", "boom bap", "phonk", "crunk"),
            METAL to listOf("metal", "metalcore", "deathcore", "djent", "grindcore"),
            ROCK to listOf("rock", "punk", "grunge", "emo", "post-hardcore", "shoegaze", "rock and roll"),
            ALTERNATIVE to listOf("alternative", "indie", "alt"),
            ELECTRONIC to listOf(
                "electronic", "electro", "edm", "house", "techno", "trance", "dubstep", "drum and bass", "drum & bass", "dnb",
                "dance", "synthwave", "synthpop", "synth-pop", "synth", "ambient", "garage", "hardstyle", "breakbeat", "idm",
                "downtempo", "chillwave", "future bass", "eurodance", "disco", "hyperpop",
            ),
            RNB to listOf("r&b", "rnb", "soul", "funk", "neo soul", "motown", "new jack swing", "quiet storm"),
            POP to listOf("pop", "europop", "bubblegum", "afrobeats", "afropop", "amapiano"),
            JAZZ to listOf("jazz", "swing", "bebop", "big band"),
            BLUES to listOf("blues"),
            CLASSICAL to listOf("classical", "orchestral", "orchestra", "baroque", "opera", "symphony", "chamber music", "choral"),
            COUNTRY to listOf("country", "americana", "bluegrass", "honky tonk"),
            FOLK to listOf("folk", "acoustic", "singer-songwriter", "singer/songwriter"),
            LATIN to listOf(
                "latin", "reggaeton", "salsa", "bachata", "cumbia", "bossa nova", "samba", "sertanejo", "corrido", "corridos",
                "regional mexican", "dembow", "merengue", "urbano", "mpb", "tango", "flamenco",
            ),
            REGGAE to listOf("reggae", "dancehall", "ska", "dub"),
            SOUNDTRACK to listOf("soundtrack", "film score", "score", "video game music", "musical", "show tunes", "anime", "ost", "cinematic"),
        )

        // Whole words only ("dub" isn't "dubstep", "dance" isn't "dancehall").
        private val patterns = words.map { (g, list) ->
            g to Regex("(?<![a-z0-9])(?:" + list.joinToString("|") { Regex.escape(it) } + ")(?![a-z0-9])")
        }

        fun fromLabel(label: String): List<BroadGenre> {
            val l = label.lowercase().trim()
            exact[l]?.let { return it }
            return patterns.filter { it.second.containsMatchIn(l) }.map { it.first }
        }
    }
}

/** What the lookups said about one song. */
@Serializable
data class GenreVerdict(
    /** Votes per broad genre (by label; Deezer and MusicBrainz count the same). */
    val scores: Map<String, Double>,
    val deezer: String? = null,
    val musicBrainz: String? = null,
    /** Milliseconds since 1970. */
    val checked: Long = System.currentTimeMillis(),
) {
    val winner: BroadGenre?
        get() {
            val best = scores.entries.sortedWith(compareByDescending<Map.Entry<String, Double>> { it.value }.thenBy { if (it.key == deezer) 0 else 1 }).firstOrNull()
            return if (best != null && best.value > 0) BroadGenre.of(best.key) else null
        }

    /** The two sources picked different genres. */
    val disputed: Boolean get() = deezer != null && musicBrainz != null && deezer != musicBrainz
}

/**
 * Splitting a playlist by genre: each song is looked up in Deezer (its album's genre) and MusicBrainz (its
 * artist's genres, weighted by votes), and the two vote. Results are kept, so splitting again is quick.
 */
object GenreSplit {
    const val FOLDER = "Genres"

    var running by mutableStateOf(false)
        private set
    var processed by mutableStateOf(0)
        private set
    var total by mutableStateOf(0)
        private set
    val verdicts = mutableStateMapOf<String, GenreVerdict>()

    private val json = Json { ignoreUnknownKeys = true }
    private var cache: MutableMap<String, GenreVerdict>? = null

    private fun cacheFile(context: Context) = File(context.filesDir, "genre-cache.json")

    private fun loadCache(context: Context): MutableMap<String, GenreVerdict> {
        cache?.let { return it }
        val m = runCatching { json.decodeFromString<Map<String, GenreVerdict>>(cacheFile(context).readText()) }.getOrNull()?.toMutableMap()
            ?: mutableMapOf()
        cache = m
        return m
    }

    suspend fun lookUp(context: Context, tracks: List<Track>) {
        val songs = tracks.filter { it.podcast != true }.distinctBy { it.id }
        running = true
        total = songs.size
        processed = 0
        verdicts.clear()
        val known = withContext(Dispatchers.IO) { loadCache(context) }
        val lookups = Lookups()
        val gate = Semaphore(4)
        val fresh = System.currentTimeMillis() - 60L * 86_400_000L
        coroutineScope {
            songs.map { t ->
                async(Dispatchers.IO) {
                    gate.withPermit {
                        val v = known[t.id]?.takeIf { it.checked > fresh } ?: lookups.verdict(t.title, t.artist, t.duration)
                        withContext(Dispatchers.Main) {
                            if (v != null) {
                                verdicts[t.id] = v
                                known[t.id] = v
                            }
                            processed++
                        }
                    }
                }
            }.awaitAll()
        }
        withContext(Dispatchers.IO) { runCatching { cacheFile(context).writeText(json.encodeToString<Map<String, GenreVerdict>>(known.toMap())) } }
        running = false
    }

    fun playlistName(source: String, g: BroadGenre) = "$source · ${g.label}"

    /** The genre playlists a split of this playlist already made (the ones a new split updates). */
    fun existing(source: String): Map<BroadGenre, Playlist> {
        val folder = Library.folders.firstOrNull { it.name == FOLDER } ?: return emptyMap()
        val inFolder = Library.playlists.filter { it.folder == folder.id }
        return BroadGenre.entries.mapNotNull { g -> inFolder.firstOrNull { it.name == playlistName(source, g) }?.let { g to it } }.toMap()
    }

    /** Creates the genre playlists (or updates the ones an earlier split made) in the Genres folder. Nothing else changes. */
    fun save(source: String, groups: Map<BroadGenre, List<Track>>): Int {
        val folder = Library.folders.firstOrNull { it.name == FOLDER } ?: Library.createFolder(FOLDER)
        val made = existing(source)
        var count = 0
        for (g in BroadGenre.entries) {
            val tracks = groups[g].orEmpty().distinctBy { it.id }
            if (tracks.isEmpty()) continue
            val old = made[g]
            if (old != null) {
                // Songs it already had keep their date.
                val dates = old.tracks.associate { it.id to it.added }
                Library.setTracks(old.id, tracks.map { it.copy(added = dates[it.id] ?: it.added ?: nowApple()) })
            } else {
                val p = Library.createPlaylist(playlistName(source, g), tracks)
                Library.moveToFolder(p.id, folder.id)
            }
            count++
        }
        return count
    }

    /** The two lookups. MusicBrainz asks for one request a second at most: its requests wait their turn. */
    private class Lookups {
        private val client = HttpDownloader.shared.client
        private val mbTurn = Mutex()
        private var lastMb = 0L
        private val artistGenres = mutableMapOf<String, List<Pair<String, Int>>>()
        private val albumGenres = mutableMapOf<Long, List<String>>()
        private val lock = Mutex()

        suspend fun verdict(rawTitle: String, rawArtist: String, duration: Double?): GenreVerdict? {
            val title = cleanTitle(rawTitle)
            val artist = mainArtist(rawArtist)
            val scores = mutableMapOf<String, Double>()
            var deezerPick: String? = null
            var mbPick: String? = null
            deezerGenres(title, artist, duration)?.takeIf { it.isNotEmpty() }?.let { labels ->
                // Deezer: the song's album genres (2 votes, shared between them).
                val mine = mutableMapOf<String, Double>()
                for (l in labels) {
                    val gs = BroadGenre.fromLabel(l)
                    for (g in gs) mine[g.label] = (mine[g.label] ?: 0.0) + 2.0 / labels.size / gs.size
                }
                mine.forEach { (k, v) -> scores[k] = (scores[k] ?: 0.0) + v }
                deezerPick = mine.maxByOrNull { it.value }?.key
            }
            musicBrainzGenres(title, artist, duration)?.takeIf { it.isNotEmpty() }?.let { genres ->
                // MusicBrainz: the artist's genres, by how many people voted for each (2 votes in all).
                val totalVotes = genres.sumOf { maxOf(it.second, 1) }.toDouble()
                val mine = mutableMapOf<String, Double>()
                for ((l, n) in genres) {
                    val gs = BroadGenre.fromLabel(l)
                    for (g in gs) mine[g.label] = (mine[g.label] ?: 0.0) + 2.0 * maxOf(n, 1) / totalVotes / gs.size
                }
                mine.forEach { (k, v) -> scores[k] = (scores[k] ?: 0.0) + v }
                mbPick = mine.maxByOrNull { it.value }?.key
            }
            if (scores.isEmpty()) return null
            return GenreVerdict(scores, deezerPick, mbPick)
        }

        private suspend fun deezerGenres(title: String, artist: String, duration: Double?): List<String>? {
            val url = "https://api.deezer.com/search".toHttpUrl().newBuilder()
                .addQueryParameter("q", "$artist $title").addQueryParameter("limit", "10").build()
            val data = (get(url.toString()) as? JsonObject)?.get("data") as? JsonArray ?: return null
            // The same song by the same artist (and about as long, when Drift knows how long it is).
            val match = data.firstOrNull { e ->
                val o = e as? JsonObject ?: return@firstOrNull false
                val name = ((o["artist"] as? JsonObject)?.get("name") as? JsonPrimitive)?.content ?: return@firstOrNull false
                val t = (o["title"] as? JsonPrimitive)?.content ?: return@firstOrNull false
                if (!sameArtist(name, artist) || !sameTitle(t, title)) return@firstOrNull false
                val d = (o["duration"] as? JsonPrimitive)?.doubleOrNull
                if (duration != null && d != null && d > 0) kotlin.math.abs(d - duration) <= 10 else true
            } as? JsonObject
            val album = (((match?.get("album") as? JsonObject)?.get("id")) as? JsonPrimitive)?.content?.toLongOrNull() ?: return null
            lock.withLock { albumGenres[album] }?.let { return it }
            val a = get("https://api.deezer.com/album/$album") as? JsonObject ?: return null
            val names = (((a["genres"] as? JsonObject)?.get("data")) as? JsonArray).orEmpty()
                .mapNotNull { ((it as? JsonObject)?.get("name") as? JsonPrimitive)?.content }
            lock.withLock { albumGenres[album] = names }
            return names
        }

        private suspend fun musicBrainzGenres(title: String, artist: String, duration: Double?): List<Pair<String, Int>>? {
            fun quoted(s: String) = "\"" + s.replace("\\", "").replace("\"", "") + "\""
            val url = "https://musicbrainz.org/ws/2/recording/".toHttpUrl().newBuilder()
                .addQueryParameter("query", "recording:${quoted(title)} AND artist:${quoted(artist)}")
                .addQueryParameter("fmt", "json").addQueryParameter("limit", "8").build()
            val recs = (musicBrainz(url.toString()) as? JsonObject)?.get("recordings") as? JsonArray ?: return null
            // The best match by that artist (and about as long, when known).
            val match = recs.firstOrNull { e ->
                val r = e as? JsonObject ?: return@firstOrNull false
                if (((r["score"] as? JsonPrimitive)?.intOrNull ?: 0) < 80) return@firstOrNull false
                val credit = (r["artist-credit"] as? JsonArray)?.firstOrNull() as? JsonObject ?: return@firstOrNull false
                val name = (credit["name"] as? JsonPrimitive)?.content ?: return@firstOrNull false
                if (!sameArtist(name, artist)) return@firstOrNull false
                val ms = (r["length"] as? JsonPrimitive)?.doubleOrNull
                if (duration != null && ms != null && ms > 0) kotlin.math.abs(ms / 1000 - duration) <= 10 else true
            } as? JsonObject
            val credit = (match?.get("artist-credit") as? JsonArray)?.firstOrNull() as? JsonObject
            val id = (((credit?.get("artist")) as? JsonObject)?.get("id") as? JsonPrimitive)?.content ?: return null
            lock.withLock { artistGenres[id] }?.let { return it }
            val a = musicBrainz("https://musicbrainz.org/ws/2/artist/$id?inc=genres&fmt=json") as? JsonObject ?: return null
            val genres = (a["genres"] as? JsonArray).orEmpty().mapNotNull { g ->
                val o = g as? JsonObject ?: return@mapNotNull null
                val name = (o["name"] as? JsonPrimitive)?.content ?: return@mapNotNull null
                name to ((o["count"] as? JsonPrimitive)?.intOrNull ?: 1)
            }
            lock.withLock { artistGenres[id] = genres }
            return genres
        }

        /** One request a second, with a short wait and another try when it's busy. */
        private suspend fun musicBrainz(url: String): JsonElement? {
            repeat(3) { attempt ->
                // Its turn is taken before waiting, so lookups running side by side don't go at once.
                val slot = mbTurn.withLock {
                    val s = maxOf(System.currentTimeMillis(), lastMb + 1100)
                    lastMb = s
                    s
                }
                val wait = slot - System.currentTimeMillis()
                if (wait > 0) delay(wait)
                val req = Request.Builder().url(url)
                    .header("User-Agent", "Drift/1.0 (https://github.com/LordxHobo/Drift)")
                    .header("Accept", "application/json").build()
                val result = runCatching {
                    client.newCall(req).execute().use { r -> r.code to (if (r.isSuccessful) r.body?.string() else null) }
                }.getOrNull() ?: return null
                if (result.first == 503 || result.first == 429) {
                    delay(2000L + attempt * 2000L)
                    return@repeat
                }
                return result.second?.let { runCatching { json.parseToJsonElement(it) }.getOrNull() }
            }
            return null
        }

        private fun get(url: String): JsonElement? = runCatching {
            client.newCall(Request.Builder().url(url).build()).execute().use { r ->
                if (!r.isSuccessful) null else r.body?.string()?.let { json.parseToJsonElement(it) }
            }
        }.getOrNull()
    }

    // Matching names

    private val noise = Regex(
        "\\s*[(\\[][^)\\]]*(official|video|audio|lyric|lyrics|visuali[sz]er|remaster(ed)?|hd|4k|explicit|clean|music video|mv|live)[^)\\]]*[)\\]]",
        RegexOption.IGNORE_CASE,
    )
    private val feat = Regex("\\s*[(\\[]?\\b(feat\\.?|ft\\.?|featuring)\\s[^)\\]]*[)\\]]?", RegexOption.IGNORE_CASE)

    /** The title without "(Official Video)", "[Lyrics]", "feat. …" and the like. */
    fun cleanTitle(s: String) = s.replace(noise, "").replace(feat, "").trim()

    /** The first artist of "A, B & C feat. D". */
    fun mainArtist(s: String): String {
        var a = s.split(',', '&').first()
        for (sep in listOf(" feat. ", " feat ", " ft. ", " x ", " X ", " with ")) {
            val i = a.indexOf(sep)
            if (i >= 0) a = a.substring(0, i)
        }
        return a.replace(" - Topic", "").trim()
    }

    private fun simple(s: String) = Normalizer.normalize(s, Normalizer.Form.NFD)
        .replace(Regex("\\p{M}"), "").lowercase().filter { it.isLetterOrDigit() }

    private fun sameArtist(a: String, b: String): Boolean {
        val x = simple(a)
        val y = simple(b)
        return x.isNotEmpty() && y.isNotEmpty() && (x == y || x.startsWith(y) || y.startsWith(x))
    }

    private fun sameTitle(a: String, b: String): Boolean {
        val x = simple(cleanTitle(a))
        val y = simple(b)
        return x.isNotEmpty() && y.isNotEmpty() && (x == y || x.contains(y) || y.contains(x))
    }
}
