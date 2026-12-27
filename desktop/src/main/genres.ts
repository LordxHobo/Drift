// Split by genre: each song is looked up in Deezer (its album's genre) and MusicBrainz (its artist's genres,
// weighted by votes), and the two vote. Results are kept, so splitting again is quick.
import type { Track } from '@shared/types'
import { GENRES, GENRE_FOLDER, genrePlaylistName, genresFromLabel } from '@shared/genres'
import type { BroadGenre, GenreVerdict } from '@shared/genres'
import * as store from './store'

const CACHE = 'genre-cache.json'
const UA = 'Drift/1.0 (https://github.com/LordxHobo/Drift)'
const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms))

let cache: Record<string, GenreVerdict> | null = null

/** Looks every song up (four at a time; MusicBrainz paces itself), reporting progress as 'genres' events. */
export async function lookUp(tracks: Track[]): Promise<Record<string, GenreVerdict>> {
  cache ??= store.readJSON<Record<string, GenreVerdict>>(CACHE, {})
  const known = cache
  const songs = [...new Map(tracks.filter((t) => !t.podcast).map((t) => [t.id, t])).values()]
  const out: Record<string, GenreVerdict> = {}
  const look = new Lookups()
  const fresh = Date.now() - 60 * 86_400_000
  let processed = 0
  let next = 0
  store.emit('genres', { processed, total: songs.length })
  const worker = async (): Promise<void> => {
    while (next < songs.length) {
      const t = songs[next++]
      const cached = known[t.id]
      const v = cached && cached.checked > fresh ? cached : await look.verdict(t.title, t.artist, t.duration ?? null)
      if (v) out[t.id] = known[t.id] = v
      processed++
      store.emit('genres', { processed, total: songs.length })
    }
  }
  await Promise.all([worker(), worker(), worker(), worker()])
  store.writeJSON(CACHE, known)
  return out
}

/** The genres an earlier split of this playlist already made playlists for (a new split updates those). */
export function existing(source: string): BroadGenre[] {
  const lib = store.getLibrary()
  const folder = lib.folders?.find((f) => f.name === GENRE_FOLDER)
  if (!folder) return []
  const names = new Set(lib.playlists.filter((p) => p.folder === folder.id).map((p) => p.name))
  return GENRES.filter((g) => names.has(genrePlaylistName(source, g)))
}

/** Creates the genre playlists (or updates the ones an earlier split made) in the Genres folder. Nothing else changes. */
export function save(source: string, groups: Partial<Record<BroadGenre, Track[]>>): number {
  const lib = store.getLibrary()
  const folderId = lib.folders?.find((f) => f.name === GENRE_FOLDER)?.id ?? store.createFolder(GENRE_FOLDER)
  let count = 0
  for (const g of GENRES) {
    const tracks = groups[g] ?? []
    if (!tracks.length) continue
    const name = genrePlaylistName(source, g)
    const old = store.getLibrary().playlists.find((p) => p.folder === folderId && p.name === name)
    if (old) store.setPlaylistTracks(old.id, tracks)
    else store.setPlaylistFolder(store.createPlaylist(name, tracks), folderId)
    count++
  }
  return count
}

class Lookups {
  private lastMusicBrainz = 0
  private artistGenres = new Map<string, [string, number][]>()
  private albumGenres = new Map<number, string[]>()

  async verdict(rawTitle: string, rawArtist: string, duration: number | null): Promise<GenreVerdict | null> {
    const title = cleanTitle(rawTitle)
    const artist = mainArtist(rawArtist)
    const scores: Partial<Record<BroadGenre, number>> = {}
    const pick = (m: Partial<Record<BroadGenre, number>>): BroadGenre | null =>
      (Object.entries(m).sort((a, b) => (b[1] ?? 0) - (a[1] ?? 0))[0]?.[0] as BroadGenre | undefined) ?? null
    const add = (m: Partial<Record<BroadGenre, number>>): void => {
      for (const [k, v] of Object.entries(m)) scores[k as BroadGenre] = (scores[k as BroadGenre] ?? 0) + (v ?? 0)
    }
    let deezer: BroadGenre | null = null
    let musicBrainz: BroadGenre | null = null

    // Deezer: the song's album genres (2 votes, shared between them).
    const labels = await this.deezerGenres(title, artist, duration).catch(() => null)
    if (labels?.length) {
      const mine: Partial<Record<BroadGenre, number>> = {}
      for (const l of labels) {
        const gs = genresFromLabel(l)
        for (const g of gs) mine[g] = (mine[g] ?? 0) + 2 / labels.length / gs.length
      }
      add(mine)
      deezer = pick(mine)
    }
    // MusicBrainz: the artist's genres, by how many people voted for each (2 votes in all).
    const genres = await this.musicBrainzGenres(title, artist, duration).catch(() => null)
    if (genres?.length) {
      const total = genres.reduce((s, [, n]) => s + Math.max(n, 1), 0)
      const mine: Partial<Record<BroadGenre, number>> = {}
      for (const [l, n] of genres) {
        const gs = genresFromLabel(l)
        for (const g of gs) mine[g] = (mine[g] ?? 0) + (2 * Math.max(n, 1)) / total / gs.length
      }
      add(mine)
      musicBrainz = pick(mine)
    }
    if (!Object.keys(scores).length) return null
    return { scores, deezer, musicBrainz, checked: Date.now() }
  }

  private async deezerGenres(title: string, artist: string, duration: number | null): Promise<string[] | null> {
    const url = `https://api.deezer.com/search?${new URLSearchParams({ q: `${artist} ${title}`, limit: '10' })}`
    const json = (await getJSON(url)) as { data?: { title?: string; duration?: number; artist?: { name?: string }; album?: { id?: number } }[] } | null
    // The same song by the same artist (and about as long, when Drift knows how long it is).
    const match = json?.data?.find((d) => {
      if (!d.artist?.name || !d.title || !sameArtist(d.artist.name, artist) || !sameTitle(d.title, title)) return false
      return duration && d.duration ? Math.abs(d.duration - duration) <= 10 : true
    })
    const album = match?.album?.id
    if (!album) return null
    const known = this.albumGenres.get(album)
    if (known) return known
    const a = (await getJSON(`https://api.deezer.com/album/${album}`)) as { genres?: { data?: { name?: string }[] } } | null
    if (!a) return null
    const names = (a.genres?.data ?? []).map((g) => g.name).filter((n): n is string => !!n)
    this.albumGenres.set(album, names)
    return names
  }

  private async musicBrainzGenres(title: string, artist: string, duration: number | null): Promise<[string, number][] | null> {
    const quoted = (s: string): string => `"${s.replace(/[\\"]/g, '')}"`
    const url = `https://musicbrainz.org/ws/2/recording/?${new URLSearchParams({
      query: `recording:${quoted(title)} AND artist:${quoted(artist)}`,
      fmt: 'json',
      limit: '8'
    })}`
    type Rec = { score?: number; length?: number; 'artist-credit'?: { name?: string; artist?: { id?: string } }[] }
    const json = (await this.musicBrainz(url)) as { recordings?: Rec[] } | null
    // The best match by that artist (and about as long, when known).
    const match = json?.recordings?.find((r) => {
      const name = r['artist-credit']?.[0]?.name
      if ((r.score ?? 0) < 80 || !name || !sameArtist(name, artist)) return false
      return duration && r.length ? Math.abs(r.length / 1000 - duration) <= 10 : true
    })
    const id = match?.['artist-credit']?.[0]?.artist?.id
    if (!id) return null
    const known = this.artistGenres.get(id)
    if (known) return known
    const a = (await this.musicBrainz(`https://musicbrainz.org/ws/2/artist/${id}?inc=genres&fmt=json`)) as { genres?: { name?: string; count?: number }[] } | null
    if (!a) return null
    const genres = (a.genres ?? []).filter((g) => g.name).map((g): [string, number] => [g.name as string, g.count ?? 1])
    this.artistGenres.set(id, genres)
    return genres
  }

  /** One request a second, with a short wait and another try when it's busy. */
  private async musicBrainz(url: string): Promise<unknown> {
    for (let attempt = 0; attempt < 3; attempt++) {
      // Its turn is taken before waiting, so lookups running side by side don't go at once.
      const slot = Math.max(Date.now(), this.lastMusicBrainz + 1100)
      this.lastMusicBrainz = slot
      const wait = slot - Date.now()
      if (wait > 0) await sleep(wait)
      const r = await fetch(url, { headers: { 'User-Agent': UA, Accept: 'application/json' }, signal: AbortSignal.timeout(20_000) }).catch(() => null)
      if (!r) return null
      if (r.status === 503 || r.status === 429) {
        await sleep(2000 + attempt * 2000)
        continue
      }
      return r.ok ? r.json().catch(() => null) : null
    }
    return null
  }
}

async function getJSON(url: string): Promise<unknown> {
  const r = await fetch(url, { signal: AbortSignal.timeout(20_000) }).catch(() => null)
  return r?.ok ? r.json().catch(() => null) : null
}

// MARK: Matching names

const noise = /\s*[([][^)\]]*(official|video|audio|lyric|lyrics|visuali[sz]er|remaster(ed)?|hd|4k|explicit|clean|music video|mv|live)[^)\]]*[)\]]/gi
const feat = /\s*[([]?\b(feat\.?|ft\.?|featuring)\s[^)\]]*[)\]]?/gi

/** The title without "(Official Video)", "[Lyrics]", "feat. …" and the like. */
export function cleanTitle(s: string): string {
  return s.replace(noise, '').replace(feat, '').trim()
}

/** The first artist of "A, B & C feat. D". */
export function mainArtist(s: string): string {
  let a = s.split(/[,&]/)[0]
  for (const sep of [' feat. ', ' feat ', ' ft. ', ' x ', ' X ', ' with ']) {
    const i = a.indexOf(sep)
    if (i >= 0) a = a.slice(0, i)
  }
  return a.replace(' - Topic', '').trim()
}

const simple = (s: string): string => s.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase().replace(/[^\p{L}\p{N}]/gu, '')

function sameArtist(a: string, b: string): boolean {
  const x = simple(a)
  const y = simple(b)
  return !!x && !!y && (x === y || x.startsWith(y) || y.startsWith(x))
}

function sameTitle(a: string, b: string): boolean {
  const x = simple(cleanTitle(a))
  const y = simple(b)
  return !!x && !!y && (x === y || x.includes(y) || y.includes(x))
}
