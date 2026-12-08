// Finding a playable audio link for a song, and passing the audio to the window (drift://stream/<id>).
import { app, net } from 'electron'
import { join } from 'node:path'
import { createReadStream, existsSync, openSync, closeSync, readFileSync, statSync, writeSync, writeFileSync } from 'node:fs'
import { Readable } from 'node:stream'
import { request as httpsRequest } from 'node:https'
import vm from 'node:vm'
import { Innertube, Platform, UniversalCache } from 'youtubei.js'
import type { Types } from 'youtubei.js'
import type { StreamInfo, Track } from '@shared/types'
import { albumVersion, explicitVersion, sameSong, versions as songVersions } from './ytmusic'
import { getSettings } from './store'
import { playbackCookie } from './ytviewer'

// YouTube scrambles part of each audio link; the code that unscrambles it comes from YouTube's own
// player. It runs in a separate context with only a few web basics (no require, process or files).
// youtubei.js adds the call itself (it ends with "return process(…)"), so the code runs as a function body.
Platform.shim.eval = (data) => {
  const context = { URL, URLSearchParams, TextEncoder, TextDecoder, atob, btoa }
  return vm.runInNewContext(`(function () {\n${data.output}\n})()`, context, { timeout: 5000 })
}

// MARK: YouTube visitor ID

// YouTube treats requests without a real visitor ID as likely bots ("Sign in to confirm you're not a
// bot"). Like the phone, Drift gets one from YouTube itself once and keeps reusing it.
const visitorFile = (): string => join(app.getPath('userData'), 'visitor.json')
let visitorData: string | undefined
let visitorLoaded = false
let warmUpTask: Promise<void> | undefined

function loadVisitor(): void {
  if (visitorLoaded) return
  visitorLoaded = true
  try {
    visitorData = JSON.parse(readFileSync(visitorFile(), 'utf8')).visitorData || undefined
  } catch {
    visitorData = undefined
  }
}

function setVisitor(v: string | undefined): void {
  if (!v || v === visitorData) return
  visitorData = v
  try {
    writeFileSync(visitorFile(), JSON.stringify({ visitorData: v }))
  } catch {
    // kept in memory only
  }
}

/** Gets a visitor ID before the first song (any public video works; this is YouTube's first upload). */
function warmUp(): Promise<void> {
  loadVisitor()
  if (visitorData) return Promise.resolve()
  warmUpTask ??= quickResolve('jNQXAC9IVRw')
    .then(() => undefined)
    .catch(() => undefined)
    .finally(() => (warmUpTask = undefined))
  return warmUpTask
}

// MARK: Quick path (the same request the phone makes)

const visionOS = {
  ua: 'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15',
  clientNumber: '101',
  version: '1.02'
}

class NotPlayable extends Error {}

/**
 * YouTube's visionOS app gets direct audio links in one request, without the web page or the
 * unscrambling step. This is the phone's quick path, unchanged.
 */
/**
 * A request over IPv4 only. YouTube flags addresses one at a time: when it blocks a computer's IPv6
 * address ("confirm you're not a bot", in the browser too), its IPv4 address often still works.
 */
async function ipv4Fetch(input: string | URL | Request, init?: RequestInit): Promise<Response> {
  const req = input instanceof Request ? input : undefined
  const url = new URL(req ? req.url : String(input))
  const headers = Object.fromEntries(new Headers(init?.headers ?? req?.headers).entries())
  const body = init?.body != null ? init.body : req && req.method !== 'GET' && req.method !== 'HEAD' ? await req.text() : undefined
  const signal = init?.signal ?? req?.signal ?? undefined
  return new Promise<Response>((resolve, reject) => {
    const r = httpsRequest(url, { method: init?.method ?? req?.method ?? 'GET', headers, family: 4, signal }, (res) => {
      const out = new Headers()
      for (const [k, v] of Object.entries(res.headers)) {
        if (v != null) out.set(k, Array.isArray(v) ? v.join(', ') : String(v))
      }
      const status = res.statusCode ?? 502
      const empty = status === 204 || status === 304 || init?.method === 'HEAD'
      resolve(new Response(empty ? null : (Readable.toWeb(res) as ReadableStream<Uint8Array>), { status, headers: out }))
    })
    r.on('error', reject)
    if (body != null) r.write(typeof body === 'string' ? body : Buffer.from(body as ArrayBuffer))
    r.end()
  })
}

/**
 * How Drift talks to YouTube, tried in order until one isn't refused:
 * - Chromium's network stack (Electron's net.fetch), which looks like a real browser to YouTube;
 * - Node's own fetch;
 * - IPv4 only, for when YouTube has blocked the computer's IPv6 address. The audio links YouTube gives
 *   only work from the address that asked, so the songs then load over IPv4 too (`Resolved.ipv4`).
 */
const transports: Array<{ name: string; fetch: (input: string | URL | Request, init?: RequestInit) => Promise<Response> }> = [
  { name: 'chromium', fetch: (input, init) => net.fetch(input instanceof URL ? input.toString() : input, init) },
  { name: 'node', fetch: (input, init) => fetch(input, init) },
  { name: 'ipv4', fetch: ipv4Fetch }
]
/** The one that worked last (tried first next time). */
let transport = 0
/** IPv4 is what works right now (the fallback clients use it too). */
const onIPv4 = (): boolean => transports[transport].name === 'ipv4'

const isBotCheck = (message: string): boolean => /not a bot|sign in to confirm|LOGIN_REQUIRED/i.test(message)

async function quickResolve(id: string, want: Want = { kind: 'audio' }): Promise<Resolved> {
  let firstError: unknown
  for (let n = 0; n < transports.length; n++) {
    const i = (transport + n) % transports.length
    try {
      const r = await quickResolveWith(transports[i].fetch, id, want)
      transport = i
      return { ...r, ipv4: transports[i].name === 'ipv4' }
    } catch (e) {
      // YouTube's answer is the one worth showing (not, say, "no IPv4 connection").
      if (firstError === undefined || (e instanceof NotPlayable && !(firstError instanceof NotPlayable))) firstError = e
      // Only worth another way when YouTube didn't like how it was asked (or couldn't be reached).
      const message = e instanceof Error ? e.message : String(e)
      if (e instanceof NotPlayable && !isBotCheck(message)) throw e
    }
  }
  throw firstError
}

async function quickResolveWith(
  send: (input: string | URL | Request, init?: RequestInit) => Promise<Response>,
  id: string,
  want: Want
): Promise<Resolved> {
  loadVisitor()
  const client: Record<string, unknown> = {
    clientName: 'VISIONOS',
    clientVersion: visionOS.version,
    deviceMake: 'Apple',
    deviceModel: 'RealityDevice17,1',
    osName: 'visionOS',
    osVersion: '26.5.23O471',
    userAgent: visionOS.ua,
    hl: 'en',
    gl: 'US'
  }
  const headers: Record<string, string> = {
    'Content-Type': 'application/json',
    'User-Agent': visionOS.ua,
    'X-YouTube-Client-Name': visionOS.clientNumber,
    'X-YouTube-Client-Version': visionOS.version,
    Origin: 'https://www.youtube.com'
  }
  if (visitorData) {
    headers['X-Goog-Visitor-Id'] = visitorData
    client.visitorData = visitorData
  }
  const controller = new AbortController()
  const timer = setTimeout(() => controller.abort(), 6000)
  let json: any
  try {
    const res = await send('https://www.youtube.com/youtubei/v1/player?prettyPrint=false', {
      method: 'POST',
      headers,
      body: JSON.stringify({ context: { client }, videoId: id, contentCheckOk: true, racyCheckOk: true }),
      signal: controller.signal
    })
    if (res.status !== 200) throw new Error(`YouTube answered ${res.status}`)
    json = await res.json()
  } finally {
    clearTimeout(timer)
  }
  setVisitor(json?.responseContext?.visitorData)

  const status = json?.playabilityStatus?.status
  if (status !== 'OK' || json?.videoDetails?.videoId !== id) {
    throw new NotPlayable(json?.playabilityStatus?.reason || `Not playable (${status ?? 'no answer'})`)
  }
  const formats: any[] = json?.streamingData?.adaptiveFormats ?? []
  noteHeights(id, formats.filter((f) => typeof f.url === 'string' && String(f.mimeType ?? '').startsWith('video/')).map((f) => Number(f.height ?? 0)))
  const rate = (f: any): number => Number(f.averageBitrate ?? f.bitrate ?? 0)
  const seconds = Number(json?.videoDetails?.lengthSeconds) || undefined
  let pick: any
  if (want.kind === 'video') {
    pick = pickVideo(
      formats.filter((f) => typeof f.url === 'string' && String(f.mimeType ?? '').startsWith('video/')),
      want.maxHeight,
      (f) => Number(f.height ?? 0),
      (f) => String(f.mimeType),
      rate
    )
    if (!pick) throw new NotPlayable('YouTube didn’t offer video for this episode')
  } else {
    // Direct-link audio in the original language (no dubbed tracks); AAC first, like the phone.
    const audio = formats.filter(
      (f) => typeof f.url === 'string' && String(f.mimeType ?? '').startsWith('audio/') && f.audioTrack?.audioIsDefault !== false
    )
    const aac = audio.filter((f) => String(f.mimeType).startsWith('audio/mp4'))
    pick = (aac.length ? aac : audio).sort((a, b) => rate(b) - rate(a))[0]
    if (!pick) throw new NotPlayable('YouTube didn’t offer audio for this song')
  }
  const expire = Number(new URL(pick.url).searchParams.get('expire') ?? 0) * 1000
  return {
    url: pick.url,
    mime: String(pick.mimeType).split(';')[0],
    bitrate: rate(pick),
    size: Number(pick.contentLength) || undefined,
    duration: pick.approxDurationMs ? Number(pick.approxDurationMs) / 1000 : seconds,
    client: 'VISIONOS (quick)',
    expires: Math.min(expire || Infinity, Date.now() + 3 * 3600_000) - 60_000
  }
}

/** The video heights each episode offers, learned while finding its sound. */
const heights = new Map<string, number[]>()

function noteHeights(id: string, list: number[]): void {
  const clean = [...new Set(list.filter((h) => h > 0))].sort((a, b) => a - b)
  if (clean.length) heights.set(id, clean)
}

/** The qualities to offer for an episode's video (lowest first). */
export async function videoQualities(id: string): Promise<number[]> {
  if (!heights.has(id)) await resolve(id).catch(() => undefined)
  if (!heights.has(id)) await resolve(`${id}#v720`).catch(() => undefined)
  return heights.get(id) ?? []
}

/** What to get: the audio, or the video picture (without sound) up to a height. */
type Want = { kind: 'audio' } | { kind: 'video'; maxHeight: number }

/** The sharpest picture up to the height asked for; H.264 first (easiest on the computer), then VP9, then AV1. */
function pickVideo<F>(list: F[], maxHeight: number, height: (f: F) => number, mime: (f: F) => string, rate: (f: F) => number): F | undefined {
  const codec = (f: F): number => (/avc1/.test(mime(f)) ? 0 : /vp0?9/.test(mime(f)) ? 1 : 2)
  const ok = list.filter((f) => height(f) > 0 && height(f) <= maxHeight)
  const pool = ok.length ? ok : list.slice().sort((a, b) => height(a) - height(b)).slice(0, 1)
  return pool.sort((a, b) => height(b) - height(a) || codec(a) - codec(b) || rate(b) - rate(a))[0]
}

/** Keys: "<id>" for audio, "<id>#v720" for the video picture up to 720p. */
function parseKey(key: string): { id: string; want: Want } {
  const m = /^(.+)#v(\d+)$/.exec(key)
  return m ? { id: m[1], want: { kind: 'video', maxHeight: Number(m[2]) } } : { id: key, want: { kind: 'audio' } }
}

// MARK: Full extraction (fallback)

let yt: Promise<Innertube> | undefined
/** The YouTube account's cookies the current session was made with ('' = not signed in). */
let ytCookie = ''

async function innertube(): Promise<Innertube> {
  // Signed in to YouTube (the YouTube viewer): the fallback clients ask as that account, which YouTube
  // checks far less than an anonymous app.
  const cookie = await playbackCookie().catch(() => '')
  if (cookie !== ytCookie) {
    ytCookie = cookie
    yt = undefined
  }
  // A real visitor ID from YouTube (not one made up locally, which YouTube flags as a bot).
  yt ??= Innertube.create({
    ...(cookie ? { cookie } : {}),
    retrieve_player: true,
    visitor_data: visitorData,
    // The same way as the quick path (see transports).
    fetch: (input, init) => (onIPv4() ? ipv4Fetch(input, init) : net.fetch(input instanceof URL ? input.toString() : input, init)),
    cache: new UniversalCache(true, join(app.getPath('userData'), 'youtube-cache'))
  }).catch((e) => {
    yt = undefined
    throw e
  })
  return yt
}

interface Resolved {
  url: string
  mime: string
  bitrate: number
  size?: number
  duration?: number
  client: string
  expires: number
  /** Got over IPv4: the audio has to be fetched over IPv4 too. */
  ipv4?: boolean
}

/** Fallback clients, tried in order after the quick path. */
const clients: Types.InnerTubeClient[] = ['TV', 'WEB_EMBEDDED', 'ANDROID_VR']

const resolved = new Map<string, Resolved>()
const resolving = new Map<string, Promise<Resolved>>()

function friendly(message: string): string {
  if (isBotCheck(message)) {
    return 'YouTube asked to confirm this isn’t a bot. Wait a minute and try again.'
  }
  return message
}

async function resolveFresh(key: string): Promise<Resolved> {
  const { id, want } = parseKey(key)
  await warmUp()
  let firstError: string | undefined
  try {
    return await quickResolve(id, want)
  } catch (e) {
    firstError = e instanceof Error ? e.message : String(e)
    // Some songs really aren't playable; the other clients would say the same thing. (Age-restricted ones
    // still get the other clients when signed in to YouTube: they ask as your account.)
    const signedIn = !!(await playbackCookie().catch(() => ''))
    const gone = /unavailable|private|removed|terminated/i.test(firstError) || (!signedIn && /age/i.test(firstError))
    if (e instanceof NotPlayable && gone) throw new Error(firstError)
  }

  const tube = await innertube().catch(() => undefined)
  if (!tube) throw new Error(friendly(firstError))
  for (const client of clients) {
    try {
      const info = await tube.getBasicInfo(id, { client })
      const status = info.playability_status?.status
      if (status && status !== 'OK') continue
      const formats = info.streaming_data?.adaptive_formats ?? []
      if (!heights.has(id)) noteHeights(id, formats.filter((f) => f.has_video && !f.has_audio).map((f) => f.height ?? 0))
      const format =
        want.kind === 'video'
          ? pickVideo(
              formats.filter((f) => f.has_video && !f.has_audio),
              want.maxHeight,
              (f) => f.height ?? 0,
              (f) => f.mime_type,
              (f) => f.bitrate ?? 0
            )
          : formats.filter((f) => f.has_audio && !f.has_video).sort((a, b) => (b.bitrate ?? 0) - (a.bitrate ?? 0))[0]
      if (!format) continue
      const url = await format.decipher(tube.session.player)
      if (!url) continue
      const expire = Number(new URL(url).searchParams.get('expire') ?? 0) * 1000
      return {
        ipv4: onIPv4(),
        url,
        mime: format.mime_type.split(';')[0] || (want.kind === 'video' ? 'video/mp4' : 'audio/mp4'),
        bitrate: format.bitrate,
        size: format.content_length || undefined,
        duration: format.approx_duration_ms ? format.approx_duration_ms / 1000 : undefined,
        client,
        expires: Math.min(expire || Infinity, Date.now() + 3 * 3600_000) - 60_000
      }
    } catch {
      // try the next one
    }
  }
  throw new Error(friendly(firstError))
}

export async function resolve(id: string, force = false): Promise<Resolved> {
  const known = resolved.get(id)
  if (!force && known && known.expires > Date.now()) return known
  let task = resolving.get(id)
  if (!task) {
    task = resolveFresh(id).finally(() => resolving.delete(id))
    resolving.set(id, task)
  }
  const r = await task
  resolved.set(id, r)
  return r
}

// MARK: Album versions (remembered on this computer)

/** One remembered list per combination of the two settings (album versions, explicit versions). */
const versionFile = (mode: string): string => join(app.getPath('userData'), `song-versions-${mode}.json`)
let versions: Record<string, string> | undefined
let versionsMode = ''
const notes = new Map<string, string>()

function loadVersions(mode: string): Record<string, string> {
  if (versionsMode !== mode) {
    versionsMode = mode
    versions = undefined
    notes.clear()
  }
  if (!versions) {
    try {
      versions = JSON.parse(readFileSync(versionFile(mode), 'utf8'))
    } catch {
      versions = {}
    }
  }
  return versions!
}

/** The album version (if wanted), then its explicit version (if wanted and it's clean). */
async function chooseVersion(track: Track, official: boolean, explicit: boolean): Promise<[string, string]> {
  const known = new Map<string, boolean>()
  const albums = new Map<string, string>()
  let [play, note] = official ? await albumVersion(track, known, albums) : [track.id, 'Album versions off']
  if (explicit) {
    const other = await explicitVersion(track, play, known, !official, albums).catch(() => undefined)
    if (other) {
      play = other
      note += '; explicit version found (this one was clean)'
    } else if (known.get(play) || track.explicit) {
      note += '; explicit'
    }
  }
  return [play, note]
}

async function preferredId(track: Track): Promise<string> {
  const id = track.id
  if (track.chosen) {
    notes.set(id, 'Picked with “Replace with another version”')
    return id
  }
  if (track.upload) {
    notes.set(id, 'YouTube upload (not on YouTube Music)')
    return id
  }
  const { preferOfficialAudio: official, preferExplicit: explicit } = getSettings()
  if ((!official && !explicit) || track.podcast) {
    notes.set(id, 'Off (album and explicit versions are off)')
    return id
  }
  const mode = `${official ? 'album' : ''}${explicit ? 'explicit' : ''}`
  const map = loadVersions(mode)
  if (id in map) {
    if (!notes.has(id)) notes.set(id, map[id] ? 'Remembered: other version' : 'Remembered: keep this one')
    return map[id] || id
  }
  try {
    const [play, note] = await Promise.race([
      chooseVersion(track, official, explicit),
      new Promise<never>((_, reject) => setTimeout(() => reject(new Error('timeout')), 7000))
    ])
    notes.set(id, note)
    map[id] = play === id ? '' : play
    if (Object.keys(map).length > 5000) versions = {}
    writeFileSync(versionFile(mode), JSON.stringify(versions))
    return play
  } catch {
    notes.set(id, 'Lookup failed or timed out')
    return id
  }
}

/** Gets a song ready to play and says what will actually play. */
// MARK: Downloaded songs

export interface LocalAudio {
  path: string
  mime: string
  size: number
  /** The video the audio was saved from. */
  source?: string
}

/** Set by the downloads module: the file of a downloaded song, if there is one. */
let localLookup: (id: string) => LocalAudio | undefined = () => undefined

export function setLocalLookup(f: (id: string) => LocalAudio | undefined): void {
  localLookup = f
}

/**
 * Saves a song's audio to `path` (via `path`.part, so an interrupted download carries on where it
 * stopped). Returns what was saved.
 */
/**
 * Where a song's download comes from: the version Drift plays, then the song's own video, then another
 * upload of the same song on YouTube Music (same title, artist and length: often the plain audio of an
 * age-restricted music video). The error lists what each one said.
 */
async function downloadSource(track: Track): Promise<{ playId: string; r: Resolved }> {
  const preferred = await preferredId(track)
  const ids = preferred === track.id ? [track.id] : [preferred, track.id]
  const notes: string[] = []
  for (const id of ids) {
    try {
      return { playId: id, r: await resolve(id) }
    } catch (e) {
      notes.push(e instanceof Error ? e.message : String(e))
    }
  }
  if (!(await playbackCookie().catch(() => ''))) notes.push('Not signed in to YouTube (the YouTube viewer), which age-restricted songs need.')
  const found = await songVersions(`${track.artist} ${track.title}`).catch(() => [] as Track[])
  const others = found.filter((t) => !ids.includes(t.id) && sameSong(t, track, 6)).slice(0, 3)
  for (const o of others) {
    try {
      return { playId: o.id, r: await resolve(o.id) }
    } catch (e) {
      notes.push(`Other upload: ${e instanceof Error ? e.message : String(e)}`)
    }
  }
  if (!others.length) notes.push('No other upload with the same title, artist and length.')
  throw new Error([...new Set(notes)].join(' · '))
}

export async function downloadAudio(
  track: Track,
  path: string,
  onProgress: (received: number, total: number) => void,
  cancelled: () => boolean
): Promise<{ mime: string; size: number; playId: string }> {
  if (track.audioURL) return { ...(await downloadFeed(track.audioURL, path, onProgress, cancelled)), playId: track.id }
  const { playId, r } = await downloadSource(track)
  const part = path + '.part'
  let position = existsSync(part) ? statSync(part).size : 0
  const total = r.size ?? 0
  if (total && position > total) position = 0
  const fd = openSync(part, position > 0 ? 'a' : 'w')
  try {
    while (!cancelled()) {
      if (total && position >= total) break
      const end = total ? Math.min(position + chunk - 1, total - 1) : position + chunk - 1
      const res = await fetchPiece(playId, position, end)
      if (!res.body) throw new Error('No audio')
      const reader = res.body.getReader()
      let got = 0
      for (;;) {
        const { done, value } = await reader.read()
        if (done) break
        writeSync(fd, value)
        got += value.byteLength
        position += value.byteLength
        onProgress(position, total)
        if (cancelled()) {
          await reader.cancel().catch(() => undefined)
          break
        }
      }
      // Size unknown: a short piece means the end of the file.
      if (!total && got < chunk) break
      if (got === 0) throw new Error('The download stopped')
    }
  } finally {
    closeSync(fd)
  }
  if (cancelled()) throw new Error('cancelled')
  return { mime: r.mime, size: position, playId }
}

function serveFile(local: LocalAudio, rangeHeader: string | null): Response {
  const [start, askedEnd] = parseRange(rangeHeader)
  if (start >= local.size) return new Response(null, { status: 416, headers: { 'Content-Range': `bytes */${local.size}` } })
  const end = Math.min(askedEnd ?? local.size - 1, local.size - 1)
  const body = Readable.toWeb(createReadStream(local.path, { start, end })) as ReadableStream<Uint8Array>
  return new Response(body, {
    status: 206,
    headers: {
      'Access-Control-Allow-Origin': '*',
      'Content-Type': local.mime,
      'Accept-Ranges': 'bytes',
      'Content-Length': String(end - start + 1),
      'Content-Range': `bytes ${start}-${end}/${local.size}`
    }
  })
}

/**
 * Gets the next songs ready while this one plays: which version to play for the next few, and the
 * audio link for the very next one, so they start right away.
 */
export async function prefetch(tracks: Track[]): Promise<void> {
  for (const [i, t] of tracks.slice(0, 3).entries()) {
    if (t.podcast || localLookup(t.id)) continue
    const playId = await preferredId(t).catch(() => undefined)
    if (i === 0 && playId) await resolve(playId).catch(() => undefined)
  }
}

/** The version already chosen for a song, without looking anything up (undefined = not known yet). */
function rememberedId(track: Track): string | undefined {
  if (track.chosen || track.upload || track.podcast) return track.id
  const { preferOfficialAudio: official, preferExplicit: explicit } = getSettings()
  if (!official && !explicit) return track.id
  const map = loadVersions(`${official ? 'album' : ''}${explicit ? 'explicit' : ''}`)
  return track.id in map ? map[track.id] || track.id : undefined
}

export async function prepare(track: Track): Promise<StreamInfo> {
  // Downloaded: plays from the computer, no internet needed.
  const local = localLookup(track.id)
  if (local) {
    // Skip segments only from the video the file was really saved from; not sure = none.
    const segmentsId = local.source ?? rememberedId(track) ?? ''
    return { playId: track.id, segmentsId, mime: local.mime, bitrate: track.duration ? Math.round((local.size * 8) / track.duration) : 0, size: local.size, duration: track.duration ?? undefined, client: 'Downloaded', note: 'Downloaded on this computer' }
  }
  // An episode from a show's feed: its audio file, passed through as it is.
  if (track.audioURL) {
    feedAudio.set(track.id, track.audioURL)
    return { playId: track.id, mime: 'audio/mpeg', bitrate: 0, duration: track.duration ?? undefined, client: 'Podcast feed', note: '' }
  }
  const playId = await preferredId(track)
  const r = await resolve(playId)
  return {
    playId,
    mime: r.mime,
    bitrate: r.bitrate,
    size: r.size,
    duration: r.duration,
    client: r.client,
    note: notes.get(track.id) ?? ''
  }
}

// MARK: Podcast feeds

/** Feed episodes' audio files, by episode id (from prepare). */
const feedAudio = new Map<string, string>()

/** Asks the show's host for (part of) an episode's file; redirects are followed. */
async function feedPiece(url: string, range: string | null): Promise<Response> {
  const headers: Record<string, string> = { 'User-Agent': 'Drift/1.0 (podcast app)' }
  if (range) headers.Range = range
  return net.fetch(url, { headers })
}

const feedMime = (type: string | null, url: string): string => {
  if (type && /^(audio|video)\//.test(type)) return type.split(';')[0]
  if (/\.m4a(\?|$)/i.test(url)) return 'audio/mp4'
  if (/\.(mp4|m4v)(\?|$)/i.test(url)) return 'video/mp4'
  if (/\.(ogg|opus)(\?|$)/i.test(url)) return 'audio/ogg'
  return 'audio/mpeg'
}

async function serveFeed(url: string, range: string | null): Promise<Response> {
  let res: Response
  try {
    res = await feedPiece(url, range)
  } catch (e) {
    return new Response(e instanceof Error ? e.message : 'Unavailable', { status: 502 })
  }
  if (!res.ok) return new Response(`The show's host answered ${res.status}`, { status: 502 })
  const headers = new Headers({
    'Access-Control-Allow-Origin': '*',
    'Content-Type': feedMime(res.headers.get('content-type'), res.url || url),
    'Accept-Ranges': 'bytes',
    'Cache-Control': 'no-store'
  })
  for (const h of ['content-length', 'content-range']) {
    const v = res.headers.get(h)
    if (v) headers.set(h, v)
  }
  return new Response(res.body, { status: res.status, headers })
}

/** Saves a feed episode's file (carrying on where an interrupted download stopped). */
async function downloadFeed(
  url: string,
  path: string,
  onProgress: (received: number, total: number) => void,
  cancelled: () => boolean
): Promise<{ mime: string; size: number }> {
  const part = path + '.part'
  let position = existsSync(part) ? statSync(part).size : 0
  let res = await feedPiece(url, position > 0 ? `bytes=${position}-` : null)
  // The host can't carry on from there: start over.
  if (position > 0 && res.status !== 206) {
    await res.body?.cancel().catch(() => undefined)
    position = 0
    res = await feedPiece(url, null)
  }
  if (!res.ok || !res.body) throw new Error(`The show's host answered ${res.status}`)
  const length = Number(res.headers.get('content-length') ?? 0)
  const total = length > 0 ? position + length : 0
  const mime = feedMime(res.headers.get('content-type'), res.url || url)
  const fd = openSync(part, position > 0 ? 'a' : 'w')
  try {
    const reader = res.body.getReader()
    for (;;) {
      const { done, value } = await reader.read()
      if (done) break
      writeSync(fd, value)
      position += value.byteLength
      onProgress(position, total)
      if (cancelled()) {
        await reader.cancel().catch(() => undefined)
        break
      }
    }
  } finally {
    closeSync(fd)
  }
  if (cancelled()) throw new Error('cancelled')
  if (total && position < total) throw new Error('The download stopped')
  return { mime, size: position }
}

// MARK: drift://stream/<id>

/** YouTube sends audio at full speed only in pieces this size, so longer reads are split up. */
const chunk = 4 * 1024 * 1024

function parseRange(h: string | null): [number, number | undefined] {
  const m = h && /bytes=(\d*)-(\d*)/.exec(h)
  if (!m) return [0, undefined]
  return [Number(m[1] || 0), m[2] ? Number(m[2]) : undefined]
}

async function fetchPiece(id: string, start: number, end: number): Promise<Response> {
  for (let attempt = 0; attempt < 2; attempt++) {
    const r = await resolve(id, attempt > 0)
    const init = { headers: { Range: `bytes=${start}-${end}` } }
    const res = await (r.ipv4 ? ipv4Fetch(r.url, init) : net.fetch(r.url, init)).catch(() => undefined)
    if (res && (res.status === 206 || res.status === 200)) return res
    // The link expired or was refused: get a fresh one and try once more.
    resolved.delete(id)
  }
  throw new Error('YouTube refused the audio')
}

const freshTokens = new Set<string>()

export async function handleStream(request: Request): Promise<Response> {
  const u = new URL(request.url)
  const videoId = u.pathname.replace(/^\/+/, '')
  if (process.env.DRIFT_DEBUG) console.log('[stream]', videoId, u.search, request.headers.get('range'))
  if (!/^[\w-]{6,20}$/.test(videoId)) return new Response('Bad song', { status: 400 })
  // ?v=720: the video picture (podcasts with video on), up to that height.
  const height = Number(u.searchParams.get('v'))
  const id = height > 0 ? `${videoId}#v${Math.min(2160, Math.max(144, height))}` : videoId
  // &fresh=<token>: the picture didn't load, so get a new link (once per token; the player asks many times).
  const fresh = u.searchParams.get('fresh')
  if (fresh && !freshTokens.has(fresh)) {
    freshTokens.add(fresh)
    resolved.delete(id)
  }
  const local = height > 0 ? undefined : localLookup(videoId)
  if (local) return serveFile(local, request.headers.get('range'))
  const feed = feedAudio.get(videoId)
  if (feed) return serveFeed(feed, request.headers.get('range'))
  const [start, askedEnd] = parseRange(request.headers.get('range'))

  let r: Resolved
  try {
    r = await resolve(id)
  } catch (e) {
    return new Response(e instanceof Error ? e.message : 'Unavailable', { status: 502 })
  }
  const headers = new Headers({
    'Access-Control-Allow-Origin': '*',
    'Content-Type': r.mime,
    'Accept-Ranges': 'bytes',
    'Cache-Control': 'no-store'
  })

  // Size unknown: pass YouTube's answer through as it is.
  if (!r.size) {
    try {
      const res = await fetchPiece(id, start, askedEnd ?? start + chunk - 1)
      for (const h of ['content-length', 'content-range']) {
        const v = res.headers.get(h)
        if (v) headers.set(h, v)
      }
      return new Response(res.body, { status: res.status, headers })
    } catch (e) {
      return new Response(e instanceof Error ? e.message : 'Unavailable', { status: 502 })
    }
  }

  const size = r.size
  if (start >= size) return new Response(null, { status: 416, headers: { 'Content-Range': `bytes */${size}` } })
  const last = Math.min(askedEnd ?? size - 1, size - 1)

  // The first piece is fetched before answering, so a refusal still shows up as an error.
  let first: Response
  try {
    first = await fetchPiece(id, start, Math.min(start + chunk - 1, last))
  } catch (e) {
    return new Response(e instanceof Error ? e.message : 'Unavailable', { status: 502 })
  }

  let position = start
  let reader: ReadableStreamDefaultReader<Uint8Array> | undefined = first.body?.getReader()
  let cancelled = false
  const body = new ReadableStream<Uint8Array>({
    async pull(controller) {
      try {
        while (!cancelled) {
          if (!reader) {
            if (position > last) {
              controller.close()
              return
            }
            const piece = await fetchPiece(id, position, Math.min(position + chunk - 1, last))
            reader = piece.body?.getReader()
            if (!reader) throw new Error('No audio')
          }
          const { done, value } = await reader.read()
          if (done) {
            reader = undefined
            continue
          }
          position += value.byteLength
          controller.enqueue(value)
          return
        }
      } catch (e) {
        controller.error(e)
      }
    },
    cancel() {
      cancelled = true
      void reader?.cancel().catch(() => undefined)
    }
  })

  headers.set('Content-Length', String(last - start + 1))
  headers.set('Content-Range', `bytes ${start}-${last}/${size}`)
  return new Response(body, { status: 206, headers })
}
