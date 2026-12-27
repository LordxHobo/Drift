import { useEffect, useState } from 'react'
import type { JSX } from 'react'
import { back, forward, fullPlayerStore, go, navStore, platformStore, settingsStore, useRoute, useStore } from './state'
import type { Route } from './state'
import { next, playerStore, positionStore, previous, seek, toggle } from './player'
import { accents, musicRed } from './util'
import { ContextMenu, DialogHost, Toast } from './ui'
import {
  DriftPlayerBar, DriftSidebar, FullPlayer, LyricsView, MusicSidePanel, MusicSidebar, MusicTopPlayer, SidePanel, TopBar
} from './layout'
import { AlbumPage, ArtistPage, HomePage, SearchBox, SearchPage } from './views/browse'
import { CollectionPage, LikedPage, PlaylistPage } from './views/collections'
import { SongPage } from './views/details'
import { SettingsPage } from './views/settings'
import { ImportDialog } from './views/import'
import { EditPlaylistDialog } from './views/editPlaylist'
import { GenreSplitDialog } from './views/genreSplit'
import { ReplaceDialog } from './views/replace'
import { ReportDialog } from './views/report'
import { CollabDialog } from './views/collab'
import { JamDialog } from './views/jam'
import { IncomingInvite, InviteDialog } from './views/invite'
import { SendDialog } from './views/inbox'
import { ShareDialog } from './views/share'
import { StatsPage } from './views/stats'
import { RemoteBar } from './views/remote'
import { remoteStore } from './remote'
import { PatchNotes } from './views/patchNotes'
import { EditProfileDialog } from './views/editProfile'
import { FriendsPage, SharedPlaylistPage, UserPage } from './views/social'
import { ChannelPage, PodcastsPage } from './views/podcasts'
import { MiniVideo, VideoPage } from './videoView'
import { ModeSwitch, YouTubeChannel, YouTubeChannels, YouTubeFeed, YouTubeHome, YouTubeSearch, YouTubeSidebar, YouTubeSignIn, YouTubeWatch } from './views/youtube'

function useDark(): boolean {
  const appearance = useStore(settingsStore).appearance
  const [system, setSystem] = useState(() => window.matchMedia('(prefers-color-scheme: dark)').matches)
  useEffect(() => {
    const m = window.matchMedia('(prefers-color-scheme: dark)')
    const f = (): void => setSystem(m.matches)
    m.addEventListener('change', f)
    return () => m.removeEventListener('change', f)
  }, [])
  return appearance === 'dark' || (appearance === 'device' && system)
}

function Page({ route }: { route: Route }): JSX.Element {
  switch (route.name) {
    case 'home':
      return <HomePage />
    case 'search':
      return <SearchPage q={route.q ?? ''} />
    case 'artist':
      return <ArtistPage key={route.id} id={route.id} hint={route.hint} />
    case 'album':
      return <AlbumPage key={`${route.id}${route.exact ? '!' : ''}`} id={route.id} hint={route.hint} exact={route.exact} />
    case 'playlist':
      return <PlaylistPage key={route.id} id={route.id} />
    case 'liked':
      return <LikedPage />
    case 'collection':
      return <CollectionPage key={route.kind} kind={route.kind} />
    case 'song':
      return <SongPage key={route.track.id} track={route.track} />
    case 'settings':
      return <SettingsPage />
    case 'lyrics':
      return <LyricsView />
    case 'friends':
      return <FriendsPage />
    case 'stats':
      return <StatsPage />
    case 'video':
      return <VideoPage />
    case 'podcasts':
      return <PodcastsPage q={route.q ?? ''} />
    case 'channel':
      return <ChannelPage key={route.channel.id} channel={route.channel} />
    case 'user':
      return <UserPage key={route.id} id={route.id} hint={route.hint} />
    case 'shared':
      return <SharedPlaylistPage key={`${route.playlist.ownerId}-${route.playlist.id}`} playlist={route.playlist} />
    case 'yt-home':
      return <YouTubeHome />
    case 'yt-feed':
      return <YouTubeFeed key={route.feed} feed={route.feed} />
    case 'yt-channels':
      return <YouTubeChannels />
    case 'yt-channel':
      return <YouTubeChannel key={route.id} id={route.id} />
    case 'yt-search':
      return <YouTubeSearch key={route.q} q={route.q} />
    case 'yt-watch':
      return <YouTubeWatch key={route.id} id={route.id} />
  }
}

function useShortcuts(): void {
  useEffect(() => {
    const key = (e: KeyboardEvent): void => {
      const target = e.target as HTMLElement
      const typing = target.tagName === 'INPUT' || target.tagName === 'TEXTAREA' || target.isContentEditable
      const mod = e.ctrlKey || e.metaKey
      if (e.code === 'Space' && !typing && target.getAttribute('role') !== 'slider') {
        e.preventDefault()
        toggle()
      } else if (mod && e.key === 'ArrowRight') {
        e.preventDefault()
        next()
      } else if (mod && e.key === 'ArrowLeft') {
        e.preventDefault()
        previous()
      } else if (mod && (e.key === 'l' || e.key === 'k' || e.key === 'f')) {
        e.preventDefault()
        if (useRouteName() !== 'search') go({ name: 'search' })
        window.setTimeout(() => window.dispatchEvent(new Event('drift:focus-search')), 30)
      } else if (
        (e.key === 'ArrowLeft' || e.key === 'ArrowRight') &&
        !mod && !e.altKey && !typing &&
        // Sliders, menus, lists and dialogs keep their own arrow keys.
        !target.closest('[role="slider"], [role="menu"], [role="listbox"], [role="dialog"], select') &&
        playerStore.get().current
      ) {
        // Left/right seek 5 seconds, 10 with Shift.
        e.preventDefault()
        const step = (e.shiftKey ? 10 : 5) * (e.key === 'ArrowLeft' ? -1 : 1)
        const d = playerStore.get().duration
        const to = Math.max(0, positionStore.get() + step)
        seek(d ? Math.min(d - 0.5, to) : to)
      } else if (e.altKey && e.key === 'ArrowLeft') {
        back()
      } else if (e.altKey && e.key === 'ArrowRight') {
        forward()
      } else if (mod && e.key === ',') {
        go({ name: 'settings' })
      }
    }
    // Mouse side buttons go back and forward.
    const mouse = (e: MouseEvent): void => {
      if (e.button === 3) back()
      if (e.button === 4) forward()
    }
    window.addEventListener('keydown', key)
    window.addEventListener('mouseup', mouse)
    return () => {
      window.removeEventListener('keydown', key)
      window.removeEventListener('mouseup', mouse)
    }
  }, [])
}

const useRouteName = (): string => navStore.get().stack[navStore.get().index].name

export function App(): JSX.Element {
  const settings = useStore(settingsStore)
  const platform = useStore(platformStore)
  const dark = useDark()
  const route = useRoute()
  const remoteTarget = useStore(remoteStore).target
  const full = useStore(fullPlayerStore)
  const youtube = settings.viewerMode === 'youtube'
  useShortcuts()

  useEffect(() => {
    const root = document.documentElement
    root.dataset.style = settings.style
    root.dataset.theme = dark ? 'dark' : 'light'
    root.dataset.platform = platform
    root.dataset.viewer = settings.viewerMode
    const accent = settings.style === 'music' ? musicRed : (accents[settings.accent] ?? accents[0])[dark ? 'dark' : 'light']
    root.style.setProperty('--accent', accent)
    root.style.setProperty('--accent-bright', settings.style === 'music' ? musicRed : (accents[settings.accent] ?? accents[0]).dark)
  }, [settings.style, settings.accent, dark, platform, settings.viewerMode])

  if (settings.style === 'music') {
    return (
      <div className={`app music ${full ? 'full-open' : ''}`}>
        <div className="titlebar">
          <ModeSwitch />
        </div>
        <div className="m-body">
          {youtube ? <YouTubeSidebar /> : <MusicSidebar />}
          <div className="m-main">
            {remoteTarget ? <RemoteBar music /> : <MusicTopPlayer />}
            <div className="m-content">
              <main className="main-scroll">
                <Page route={route.name === 'lyrics' ? { name: 'home' } : route} />
              </main>
              <MusicSidePanel />
            </div>
          </div>
        </div>
        <FullPlayer />
        <MiniVideo />
        <ContextMenu />
        <ImportDialog />
        <EditPlaylistDialog />
        <GenreSplitDialog />
        <ReplaceDialog />
        <ReportDialog />
        <CollabDialog />
        <JamDialog />
        <InviteDialog />
        <SendDialog />
        <YouTubeSignIn />
        <ShareDialog />
        <IncomingInvite />
        <PatchNotes />
        <EditProfileDialog />
        <DialogHost />
        <Toast />
      </div>
    )
  }

  return (
    <div className="app drift">
      <div className="titlebar">
          <ModeSwitch />
        </div>
      <div className="d-body">
        {youtube ? <YouTubeSidebar /> : <DriftSidebar />}
        <main className={`panel main ${route.name === 'lyrics' || route.name === 'video' ? 'lyrics-mode' : ''}`}>
          {route.name !== 'lyrics' && route.name !== 'video' && <TopBar>{route.name === 'search' ? <SearchBox q={route.q ?? ''} /> : null}</TopBar>}
          <div className="main-scroll">
            <Page route={route} />
          </div>
        </main>
        <SidePanel />
      </div>
      {remoteTarget ? <RemoteBar /> : <DriftPlayerBar />}
      <MiniVideo />
      <ContextMenu />
      <ImportDialog />
      <EditPlaylistDialog />
        <GenreSplitDialog />
      <ReplaceDialog />
      <ReportDialog />
      <CollabDialog />
      <JamDialog />
      <InviteDialog />
      <SendDialog />
      <YouTubeSignIn />
      <ShareDialog />
      <IncomingInvite />
      <PatchNotes />
      <EditProfileDialog />
      <DialogHost />
      <Toast />
    </div>
  )
}
