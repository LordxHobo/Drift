// The broad genres a playlist is split into, and how Deezer's and MusicBrainz's genre labels map onto them.

export const GENRES = [
  'Hip-Hop', 'Pop', 'Rock', 'Metal', 'Alternative', 'Electronic', 'R&B & Soul', 'Jazz', 'Blues',
  'Classical', 'Country', 'Folk & Acoustic', 'Latin', 'Reggae', 'Soundtrack'
] as const

export type BroadGenre = (typeof GENRES)[number]

/** What the lookups said about one song. */
export interface GenreVerdict {
  /** Votes per broad genre (Deezer and MusicBrainz count the same). */
  scores: Partial<Record<BroadGenre, number>>
  /** Each source's own pick (shown when they disagree). */
  deezer: BroadGenre | null
  musicBrainz: BroadGenre | null
  /** Milliseconds since 1970. */
  checked: number
}

export function winner(v: GenreVerdict | null | undefined): BroadGenre | null {
  if (!v) return null
  let best: BroadGenre | null = null
  let score = 0
  for (const g of GENRES) {
    const s = v.scores[g] ?? 0
    if (s > score || (s === score && s > 0 && g === v.deezer)) {
      best = g
      score = s
    }
  }
  return best
}

export function disputed(v: GenreVerdict | null | undefined): boolean {
  return !!v?.deezer && !!v.musicBrainz && v.deezer !== v.musicBrainz
}

export const GENRE_FOLDER = 'Genres'

export function genrePlaylistName(source: string, g: BroadGenre): string {
  return `${source} · ${g}`
}

/** Whole labels with a fixed meaning (checked first). */
const exact: Record<string, BroadGenre[]> = {
  'rap/hip hop': ['Hip-Hop'], 'r&b': ['R&B & Soul'], rnb: ['R&B & Soul'], 'rhythm and blues': ['R&B & Soul'],
  'soul & funk': ['R&B & Soul'], 'singer & songwriter': ['Folk & Acoustic'], 'films/games': ['Soundtrack'],
  dance: ['Electronic'], electro: ['Electronic'], 'latin music': ['Latin'], kids: [], 'asian music': []
}

/** Words in a label that point at a broad genre (a label can point at more than one: "pop rap"). */
const words: [BroadGenre, string[]][] = [
  ['Hip-Hop', ['hip hop', 'hip-hop', 'hiphop', 'rap', 'trap', 'drill', 'grime', 'boom bap', 'phonk', 'crunk']],
  ['Metal', ['metal', 'metalcore', 'deathcore', 'djent', 'grindcore']],
  ['Rock', ['rock', 'punk', 'grunge', 'emo', 'post-hardcore', 'shoegaze', 'rock and roll']],
  ['Alternative', ['alternative', 'indie', 'alt']],
  ['Electronic', ['electronic', 'electro', 'edm', 'house', 'techno', 'trance', 'dubstep', 'drum and bass', 'drum & bass', 'dnb',
    'dance', 'synthwave', 'synthpop', 'synth-pop', 'synth', 'ambient', 'garage', 'hardstyle', 'breakbeat', 'idm', 'downtempo',
    'chillwave', 'future bass', 'eurodance', 'disco', 'hyperpop']],
  ['R&B & Soul', ['r&b', 'rnb', 'soul', 'funk', 'neo soul', 'motown', 'new jack swing', 'quiet storm']],
  ['Pop', ['pop', 'europop', 'bubblegum', 'afrobeats', 'afropop', 'amapiano']],
  ['Jazz', ['jazz', 'swing', 'bebop', 'big band']],
  ['Blues', ['blues']],
  ['Classical', ['classical', 'orchestral', 'orchestra', 'baroque', 'opera', 'symphony', 'chamber music', 'choral']],
  ['Country', ['country', 'americana', 'bluegrass', 'honky tonk']],
  ['Folk & Acoustic', ['folk', 'acoustic', 'singer-songwriter', 'singer/songwriter']],
  ['Latin', ['latin', 'reggaeton', 'salsa', 'bachata', 'cumbia', 'bossa nova', 'samba', 'sertanejo', 'corrido', 'corridos',
    'regional mexican', 'dembow', 'merengue', 'urbano', 'mpb', 'tango', 'flamenco']],
  ['Reggae', ['reggae', 'dancehall', 'ska', 'dub']],
  ['Soundtrack', ['soundtrack', 'film score', 'score', 'video game music', 'musical', 'show tunes', 'anime', 'ost', 'cinematic']]
]

const escape = (s: string): string => s.replace(/[.*+?^${}()|[\]\\/]/g, '\\$&')

// Whole words only ("dub" isn't "dubstep", "dance" isn't "dancehall").
const patterns: [BroadGenre, RegExp][] = words.map(([g, list]) => [g, new RegExp(`(?<![a-z0-9])(?:${list.map(escape).join('|')})(?![a-z0-9])`)])

export function genresFromLabel(label: string): BroadGenre[] {
  const l = label.toLowerCase().trim()
  if (l in exact) return exact[l]
  return patterns.filter(([, re]) => re.test(l)).map(([g]) => g)
}
