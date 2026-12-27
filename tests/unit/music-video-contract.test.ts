import { expect, test } from 'vitest'
import {
  VIDEO_FIRST_FRAME_TIMEOUT_MS,
  VIDEO_HIDE_CONTROLS_MS,
  VIDEO_LATE_SWITCH_S,
  VIDEO_RETRIES,
  VIDEO_RETRY_DELAYS_MS,
  VIDEO_RETRY_FRAME_TIMEOUT_MS,
  VIDEO_SEEK_LEAD_S,
  isSelfVideoType,
  mapPosition,
  queueCardState,
  shouldLateSwitch,
  usableVideoMatch,
  videoAccess,
  videoControlsHidden,
  videoDrift,
  videoFailureRecovery,
  videoQuality,
  type VideoNetwork,
} from '../../shared/utils/music-video'
import fixture from '../fixtures/music-video-contract.json'

// The fixture encodes NaN as a string, since JSON has no NaN literal.
const finitePosition = (value: unknown) => (value === 'NaN' ? Number.NaN : value as number)

test.each(fixture.access)('access: $name', row => {
  expect(videoAccess(row.network as VideoNetwork, row.consent)).toBe(row.access)
  expect(videoQuality(row.network as VideoNetwork)).toBe(row.quality)
})

test('constants match the shared contract fixture', () => {
  const { constants } = fixture
  expect(VIDEO_RETRIES).toBe(constants.retries)
  expect([...VIDEO_RETRY_DELAYS_MS]).toEqual(constants.retryDelaysMs)
  expect(VIDEO_HIDE_CONTROLS_MS).toBe(constants.hideControlsMs)
  expect(VIDEO_SEEK_LEAD_S).toBe(constants.seekLeadSeconds)
  expect(VIDEO_FIRST_FRAME_TIMEOUT_MS).toBe(constants.firstFrameTimeoutMs)
  expect(VIDEO_RETRY_FRAME_TIMEOUT_MS).toBe(constants.retryFrameTimeoutMs)
  expect(VIDEO_LATE_SWITCH_S).toBe(constants.lateSwitchSeconds)
})

test.each(fixture.mapPosition)('maps position $position from $from to $to', ({ position, from, to, expected }) => {
  expect(mapPosition(finitePosition(position), from, to)).toBe(expected)
})

test.each(fixture.drift)('drift for audio $audio and video $video', ({ audio, video, expected }) => {
  expect(videoDrift(audio, video)).toEqual(expected)
})

test.each(fixture.selfVideo)('self video for type $videoType', ({ videoType, self }) => {
  expect(isSelfVideoType(videoType)).toBe(self)
})

test.each(fixture.lateSwitch)('late switch at $position s', ({ position, switch: expected }) => {
  expect(shouldLateSwitch(position)).toBe(expected)
})

test.each(fixture.controlsHidden)('controls hidden for $overlay/$idle/$playing/$queueOpen', ({ overlay, idle, playing, queueOpen, hidden }) => {
  expect(videoControlsHidden({ overlay, idle, playing, queueOpen })).toBe(hidden)
})

test.each(fixture.failureRecovery)('failure recovery: $name', ({ songVideoId, songDuration, audibleVideoId, audibleDuration, position, expected }) => {
  expect(videoFailureRecovery({ songVideoId, songDuration, audibleVideoId, audibleDuration, position })).toEqual(expected)
})

test.each(fixture.usableMatch)('usable match: $name', ({ match, failed, expected }) => {
  expect(usableVideoMatch(match, failed)).toEqual(expected)
})

test.each(fixture.queueCard)('queue card: $name', ({ source, videoType, songVideoId, artworkIsVideoThumbnail, resolved, matchVideoId, failed, expected }) => {
  expect(queueCardState({ source, videoType, songVideoId, artworkIsVideoThumbnail, resolved, matchVideoId, failed })).toEqual(expected)
})
