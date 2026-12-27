// The library and settings, saved in Drift's folder on this computer.
import { app, BrowserWindow } from 'electron'
import { join } from 'node:path'
import { readFileSync, renameSync, writeFileSync } from 'node:fs'
import { randomUUID } from 'node:crypto'
import type {
  AlbumPage, ArtistPage, ArtistRef, DriftEvent, FollowedArtist, Library, NewRelease, Playlist, PlaylistChange, PlaylistFolder, Settings, Track, CoverStyle } from '@shared/types'
import { nowApple } from '@shared/types'

const path = (name: string): string => join(app.getPath('userData'), name)

function load<T>(name: string, fallback: T): T {
  try {
    return { ...fallback, ...JSON.parse(readFileSync(path(name), 'utf8')) }
  } catch {
    return fallback
  }
}

/** A saved file as it is (lists too), or the fallback. */
export function readJSON<T>(name: string, fallback: T): T {
  try {
    return JSON.parse(readFileSync(path(name), 'utf8')) as T
  } catch {
    return fallback
  }
}

export function writeJSON(name: string, value: unknown): void {
  const tmp = path(name + '.tmp')
  writeFileSync(tmp, JSON.stringify(value))
  renameSync(tmp, path(name))
}

export function emit(event: DriftEvent, payload?: unknown): void {
  for (const w of BrowserWindow.getAllWindows()) w.webContents.send('drift:event', event, payload)
}

// MARK: Settings

const defaultSettings: Settings = {
  style: 'drift',
  appearance: 'device',
  accent: 0,
  preferOfficialAudio: true,
  preferExplicit: true,
  musicIcon: 'pink',
  volume: 0.8,
  openAtLogin: false,
  openMinimized: false,
  skipNonMusic: true,
  skipSponsors: true,
  podcastSpeed: 1,
  orbitEnabled: false,
  orbitUrl: '',
  discordEnabled: false,
  discordAppId: '',
  closeToTray: true,
  podcastVideo: false,
  videoQuality: 720,
  viewerMode: 'music',
  eqEnabled: false,
  eqGains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
}

let settings: Settings | undefined

export function getSettings(): Settings {
  settings ??= load('settings.json', defaultSettings)
  return settings
}

export function setSettings(change: Partial<Settings>): Settings {
  settings = { ...getSettings(), ...change }
  writeJSON('settings.json', settings)
  if ('openAtLogin' in change) syncLoginItem()
  emit('settings', settings)
  return settings
}

/** Started by the computer at sign-in (not opened by hand), so it can start minimized. */
export const AT_LOGIN_ARG = '--at-login'

/** Registers (or removes) Drift as a sign-in app. On Windows it's started with --at-login, so it knows. */
export function syncLoginItem(): void {
  if (process.platform === 'linux') return
  const openAtLogin = getSettings().openAtLogin
  app.setLoginItemSettings(process.platform === 'win32' ? { openAtLogin, args: [AT_LOGIN_ARG] } : { openAtLogin })
}

/** Whether this start was the computer opening Drift at sign-in. */
export function openedAtLogin(): boolean {
  if (process.argv.includes(AT_LOGIN_ARG)) return true
  return process.platform === 'darwin' && app.getLoginItemSettings().wasOpenedAtLogin === true
}

// MARK: Library

let library: Library | undefined
let saveTimer: NodeJS.Timeout | undefined
let changed: () => void = () => {}

/** Called after every change made on this computer (library sync sends it on). */
export function onLocalChange(f: () => void): void {
  changed = f
}

export function getLibrary(): Library {
  library ??= load<Library>('library.json', { liked: [], playlists: [], artists: [], recent: [] })
  return library
}

const libraryListeners: (() => void)[] = []

/** Called after every change, from this computer or another device. */
export function onLibraryChange(f: () => void): void {
  libraryListeners.push(f)
}

function save(local = true): void {
  emit('library', getLibrary())
  for (const f of libraryListeners) f()
  clearTimeout(saveTimer)
  saveTimer = setTimeout(() => writeJSON('library.json', getLibrary()), 300)
  if (local) changed()
}

export function flush(): void {
  if (saveTimer) {
    clearTimeout(saveTimer)
    writeJSON('library.json', getLibrary())
  }
}

function playlist(id: string): Playlist | undefined {
  return getLibrary().playlists.find((p) => p.id === id)
}

/** Only what the phone knows about a song (keeps files small and syncs cleanly). */
function clean(t: Track): Track {
  const out: Track = { id: t.id, title: t.title, artist: t.artist }
  for (const k of ['album', 'duration', 'artworkURL', 'podcast', 'channelID', 'channelAvatar', 'published', 'upload', 'explicit', 'chosen', 'added', 'addedBy'] as const) {
    if (t[k] != null) (out as Record<string, unknown>)[k] = t[k]
  }
  return out
}

export function setLiked(t: Track, liked: boolean): void {
  const lib = getLibrary()
  const i = lib.liked.findIndex((x) => x.id === t.id)
  if (liked && i < 0) lib.liked.unshift({ ...clean(t), added: nowApple() })
  else if (!liked && i >= 0) lib.liked.splice(i, 1)
  else return
  save()
}

export function createPlaylist(name: string, tracks: Track[], extra: Partial<Playlist> = {}): string {
  const lib = getLibrary()
  const p: Playlist = {
    id: randomUUID().toUpperCase(),
    name: name.trim() || `My playlist #${lib.playlists.length + 1}`,
    tracks: stamp(tracks),
    colorIndex: lib.playlists.length,
    ...extra
  }
  lib.playlists.push(p)
  save()
  return p.id
}

/** Swaps one song for another version, in the same spot (removes it if the new one is already there). */
export function replaceTrack(place: { playlistId: string } | { liked: true }, index: number, oldId: string, track: Track): boolean {
  const lib = getLibrary()
  const list = 'liked' in place ? lib.liked : playlist(place.playlistId)?.tracks
  if (!list) return false
  const i = list[index]?.id === oldId ? index : list.findIndex((t) => t.id === oldId)
  if (i < 0) return false
  if (list.some((t, j) => j !== i && t.id === track.id)) list.splice(i, 1)
  else list[i] = { ...clean(track), added: list[i].added ?? null }
  save()
  return true
}

/** Songs as they go into a list, dated now (or with their own date, for imports). */
function stamp(tracks: Track[], keepDates = false): Track[] {
  const now = nowApple()
  return tracks.map((t) => ({ ...clean(t), added: keepDates && t.added != null ? t.added : now }))
}

export function addToPlaylist(id: string, tracks: Track[], keepDates = false): void {
  const p = playlist(id)
  if (!p) return
  p.tracks.push(...stamp(tracks, keepDates))
  save()
}

/** Sets a playlist's songs (a genre split updating its own playlists). Songs it already had keep their date. */
export function setPlaylistTracks(id: string, tracks: Track[]): void {
  const p = playlist(id)
  if (!p) return
  const dates = new Map(p.tracks.map((t) => [t.id, t.added ?? null]))
  const seen = new Set<string>()
  const now = nowApple()
  p.tracks = tracks
    .filter((t) => !seen.has(t.id) && !!seen.add(t.id))
    .map((t) => ({ ...clean(t), added: dates.get(t.id) ?? t.added ?? now }))
  save()
}

export function removeFromPlaylist(id: string, indexes: number[]): void {
  const p = playlist(id)
  if (!p) return
  const drop = new Set(indexes)
  p.tracks = p.tracks.filter((_, i) => !drop.has(i))
  save()
}

export function movePlaylistTrack(id: string, from: number, to: number): void {
  const p = playlist(id)
  if (!p || from === to || !p.tracks[from]) return
  const [t] = p.tracks.splice(from, 1)
  p.tracks.splice(Math.max(0, Math.min(to, p.tracks.length)), 0, t)
  save()
}

export function renamePlaylist(id: string, name: string): void {
  const p = playlist(id)
  if (!p || !name.trim()) return
  p.name = name.trim()
  save()
}

export function updatePlaylist(id: string, change: PlaylistChange): void {
  const p = playlist(id)
  if (!p) return
  if (change.name !== undefined && change.name.trim()) p.name = change.name.trim()
  if (change.coverStyle !== undefined) p.coverStyle = change.coverStyle
  if (change.colorIndex !== undefined) p.colorIndex = change.colorIndex
  if (change.cover !== undefined) p.cover = change.cover
  if (change.isPublic !== undefined) p.isPublic = change.isPublic
  save()
}

/** A collaborative playlist's cover as someone else set it (colour, symbol or photo). */
export function setCollabCover(id: string, c: { coverStyle: CoverStyle; coverSymbol: string | null; colorIndex: number; cover: string | null }): void {
  const p = playlist(id)
  if (!p) return
  p.colorIndex = c.colorIndex
  p.coverSymbol = c.coverSymbol
  p.cover = c.coverStyle === 'photo' ? c.cover ?? p.cover ?? null : p.cover
  p.coverStyle = c.coverStyle === 'photo' && !p.cover ? 'auto' : c.coverStyle
  save()
}

/** Empties the synced library (playlists, liked songs, artists, folders) before switching profiles. */
export function clearSyncedLibrary(): void {
  const lib = getLibrary()
  lib.playlists = []
  lib.liked = []
  lib.artists = []
  lib.folders = []
  save(false)
}

export function deletePlaylist(id: string, local = true): void {
  const lib = getLibrary()
  const before = lib.playlists.length
  lib.playlists = lib.playlists.filter((p) => p.id !== id)
  if (lib.playlists.length !== before) save(local)
}

// MARK: Folders

export function createFolder(name: string, playlistIds: string[] = []): string {
  const lib = getLibrary()
  const f: PlaylistFolder = { id: randomUUID().toUpperCase(), name: name.trim() || 'New folder' }
  lib.folders = [...(lib.folders ?? []), f]
  for (const p of lib.playlists) if (playlistIds.includes(p.id)) p.folder = f.id
  save()
  return f.id
}

export function renameFolder(id: string, name: string): void {
  const f = getLibrary().folders?.find((x) => x.id === id)
  if (!f || !name.trim()) return
  f.name = name.trim()
  save()
}

/** Deletes a folder. Its playlists stay in Your Library, outside any folder. */
export function deleteFolder(id: string): void {
  const lib = getLibrary()
  lib.folders = (lib.folders ?? []).filter((f) => f.id !== id)
  for (const p of lib.playlists) if (p.folder === id) p.folder = null
  save()
}

export function setPlaylistFolder(playlistId: string, folderId: string | null): void {
  const p = playlist(playlistId)
  if (!p || (p.folder ?? null) === folderId) return
  p.folder = folderId
  save()
}

/** Folders from other devices (library sync). */
export function replaceFolders(list: PlaylistFolder[]): void {
  getLibrary().folders = list
  save(false)
}

export function saveAlbum(page: AlbumPage): string {
  const existing = getLibrary().playlists.find((p) => p.isAlbum && p.name === page.title && p.albumArtist === page.artist)
  if (existing) return existing.id
  return createPlaylist(page.title, page.tracks, { isAlbum: true, albumArtist: page.artist })
}

export function follow(artist: ArtistRef, page: ArtistPage | null): void {
  const lib = getLibrary()
  if (lib.artists.some((a) => a.artist.id === artist.id)) return
  const known = [...(page?.albums ?? []), ...(page?.singles ?? [])].map((a) => a.id)
  lib.artists.unshift({
    artist: { id: artist.id, name: page?.name || artist.name, thumbnail: page?.thumbnail ?? artist.thumbnail ?? null },
    followedAt: nowApple(),
    known,
    newReleases: []
  })
  save()
}

export function unfollow(id: string): void {
  const lib = getLibrary()
  lib.artists = lib.artists.filter((a) => a.artist.id !== id)
  save()
}

export function played(t: Track): void {
  const lib = getLibrary()
  lib.recent = [clean(t), ...lib.recent.filter((x) => x.id !== t.id)].slice(0, 30)
  save(false)
}

/** How long a release counts as new (same as the phone). */
const newFor = 30 * 86400

/** Compares a freshly loaded artist page with what was seen before. Returns what's new. */
export function updateArtist(id: string, page: ArtistPage): NewRelease[] {
  const a = getLibrary().artists.find((x) => x.artist.id === id)
  if (!a) return []
  const releases = [...page.albums, ...page.singles]
  const known = new Set(a.known)
  const found: NewRelease[] = []
  if (!known.size) {
    a.known = releases.map((r) => r.id)
  } else {
    for (const r of releases) {
      if (known.has(r.id)) continue
      known.add(r.id)
      const n = { album: r, artistName: page.name, foundAt: nowApple() }
      a.newReleases.unshift(n)
      found.push(n)
    }
    a.known = [...known]
  }
  const cutoff = nowApple() - newFor
  a.newReleases = a.newReleases.filter((n) => n.foundAt >= cutoff)
  if (page.thumbnail) a.artist = { id, name: page.name, thumbnail: page.thumbnail }
  save(false)
  return found
}

// MARK: Changes from other devices (library sync)

export function replaceLiked(list: Track[]): void {
  getLibrary().liked = list
  save(false)
}

/** Followed artists from other devices. Keeps what this computer already knew about each. */
export function replaceFollowed(list: FollowedArtist[]): void {
  const lib = getLibrary()
  lib.artists = list.map((remote) => {
    const mine = lib.artists.find((a) => a.artist.id === remote.artist.id)
    const merged: FollowedArtist = {
      ...remote,
      known: [...(remote.known ?? [])],
      newReleases: [...(remote.newReleases ?? [])]
    }
    if (mine) {
      merged.known = [...new Set([...merged.known, ...mine.known])]
      for (const r of mine.newReleases) {
        if (!merged.newReleases.some((x) => x.album.id === r.album.id)) merged.newReleases.push(r)
      }
    }
    return merged
  })
  save(false)
}

/** A collaborative playlist as the server has it now (added at the top of the list when new). */
export function setCollabPlaylist(p: Playlist): void {
  const lib = getLibrary()
  const i = lib.playlists.findIndex((x) => x.id === p.id)
  if (i >= 0) lib.playlists[i] = { ...lib.playlists[i], ...p }
  else lib.playlists.unshift(p)
  save(false)
}

/** Marks a playlist as collaborative (or not, with null). */
export function setCollabInfo(id: string, info: Playlist['collab']): void {
  const p = playlist(id)
  if (!p) return
  p.collab = info
  save(false)
}

export function applyRemotePlaylist(p: Playlist, position: number): void {
  const lib = getLibrary()
  const i = lib.playlists.findIndex((x) => x.id === p.id)
  if (i >= 0) lib.playlists.splice(i, 1)
  lib.playlists.splice(Math.max(0, Math.min(position, lib.playlists.length)), 0, p)
  save(false)
}
