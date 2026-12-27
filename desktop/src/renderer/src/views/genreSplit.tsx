// Split by genre: looks each song up, then a review where songs can move between genres or be left out, then
// genre playlists in the Genres folder (an earlier split's playlists are updated; nothing else changes).
import { useEffect, useState } from 'react'
import type { JSX } from 'react'
import type { Track } from '@shared/types'
import { GENRES, GENRE_FOLDER, disputed, winner } from '@shared/genres'
import type { BroadGenre, GenreVerdict } from '@shared/genres'
import { drift, Store, useStore } from '../state'
import { artwork } from '../util'

export const genreSplitStore = new Store<{ source: string; tracks: Track[] } | null>(null)

export function splitByGenre(source: string, tracks: Track[]): void {
  genreSplitStore.set({ source, tracks: tracks.filter((t) => !t.podcast) })
}

export function GenreSplitDialog(): JSX.Element | null {
  const job = useStore(genreSplitStore)
  const [progress, setProgress] = useState({ processed: 0, total: 0 })
  const [verdicts, setVerdicts] = useState<Record<string, GenreVerdict> | null>(null)
  /** Each song's genre (not in here: left out). */
  const [assigned, setAssigned] = useState<Record<string, BroadGenre>>({})
  const [existing, setExisting] = useState<BroadGenre[]>([])
  const [made, setMade] = useState<number | null>(null)
  const [saving, setSaving] = useState(false)

  useEffect(() => {
    if (!job) return
    setProgress({ processed: 0, total: job.tracks.length })
    setVerdicts(null)
    setAssigned({})
    setMade(null)
    const off = drift.on('genres', (p) => setProgress(p as { processed: number; total: number }))
    let live = true
    void drift.genreExisting(job.source).then((e) => live && setExisting(e))
    void drift.genreLookUp(job.tracks).then((v) => {
      if (!live) return
      setVerdicts(v)
      const a: Record<string, BroadGenre> = {}
      for (const t of job.tracks) {
        const g = winner(v[t.id])
        if (g) a[t.id] = g
      }
      setAssigned(a)
    })
    return () => {
      live = false
      off()
    }
  }, [job])

  if (!job) return null
  const close = (): void => genreSplitStore.set(null)
  const songs = [...new Map(job.tracks.map((t) => [t.id, t])).values()]
  const groups = GENRES.map((g) => ({ genre: g, songs: songs.filter((t) => assigned[t.id] === g) }))
    .filter((g) => g.songs.length)
    .sort((a, b) => b.songs.length - a.songs.length)
  const leftOut = songs.filter((t) => !assigned[t.id])
  const updates = groups.filter((g) => existing.includes(g.genre)).length
  const creates = groups.length - updates
  const n = (k: number): string => (k === 1 ? '1 playlist' : `${k} playlists`)
  const label = !groups.length ? 'Nothing to make' : !updates ? `Create ${n(creates)}` : !creates ? `Update ${n(updates)}` : `Create ${creates}, update ${updates}`
  const setGenre = (id: string, g: BroadGenre | ''): void =>
    setAssigned((a) => {
      const next = { ...a }
      if (g) next[id] = g
      else delete next[id]
      return next
    })
  const save = (): void => {
    setSaving(true)
    const out: Partial<Record<BroadGenre, Track[]>> = {}
    for (const g of groups) out[g.genre] = g.songs
    void drift.genreSave(job.source, out).then((count) => {
      setMade(count)
      setSaving(false)
    })
  }

  const row = (t: Track): JSX.Element => {
    const v = verdicts?.[t.id]
    return (
      <div className="genre-row" key={t.id}>
        <img src={artwork(t, 80)} alt="" />
        <div className="genre-row-text">
          <div className="genre-row-title">{t.title}</div>
          <div className="genre-row-sub">{t.artist}</div>
          {v && disputed(v) && <div className="genre-row-note warn">Deezer: {v.deezer} · MusicBrainz: {v.musicBrainz}</div>}
          {!v && <div className="genre-row-note">Neither source knew this one</div>}
        </div>
        <select value={assigned[t.id] ?? ''} onChange={(e) => setGenre(t.id, e.target.value as BroadGenre | '')}>
          {GENRES.map((g) => <option key={g} value={g}>{g}</option>)}
          <option value="">Leave out</option>
        </select>
      </div>
    )
  }

  return (
    <div className="dialog-layer" onMouseDown={() => verdicts === null || made !== null ? close() : undefined}>
      <div className="dialog genre-split" onMouseDown={(e) => e.stopPropagation()} onKeyDown={(e) => e.key === 'Escape' && close()}>
        <h3>Split by genre</h3>
        {made !== null ? (
          <>
            <p>{made === 1 ? '1 genre playlist is ready' : `${made} genre playlists are ready`} in your {GENRE_FOLDER} folder, named “{job.source} · Genre”. Split again any time to update them.</p>
            <div className="dialog-buttons"><button className="btn primary" onClick={close}>Done</button></div>
          </>
        ) : verdicts === null ? (
          <>
            <div className="genre-progress"><div style={{ width: `${progress.total ? (progress.processed / progress.total) * 100 : 0}%` }} /></div>
            <p>Looking up genres · {progress.processed} of {progress.total}. Each song is checked in Deezer and MusicBrainz; songs looked up before are instant.</p>
            <div className="dialog-buttons"><button className="btn ghost" onClick={close}>Cancel</button></div>
          </>
        ) : (
          <>
            <p>Check the genres, move songs with their menu, or leave them out. The playlists go in your {GENRE_FOLDER} folder; your other playlists aren’t changed.</p>
            <div className="genre-list">
              {groups.map((g) => (
                <section key={g.genre}>
                  <div className="genre-head">
                    <strong>{g.genre} · {g.songs.length}</strong>
                    {existing.includes(g.genre) && <span className="genre-updates">updates</span>}
                    <button className="link" onClick={() => g.songs.forEach((t) => setGenre(t.id, ''))}>Leave all out</button>
                  </div>
                  {g.songs.map(row)}
                </section>
              ))}
              {leftOut.length > 0 && (
                <section>
                  <div className="genre-head"><strong>Left out · {leftOut.length}</strong></div>
                  {leftOut.map(row)}
                </section>
              )}
            </div>
            <div className="dialog-buttons">
              <button className="btn ghost" onClick={close}>Cancel</button>
              <button className="btn primary" disabled={!groups.length || saving} onClick={save}>{label}</button>
            </div>
          </>
        )}
      </div>
    </div>
  )
}
