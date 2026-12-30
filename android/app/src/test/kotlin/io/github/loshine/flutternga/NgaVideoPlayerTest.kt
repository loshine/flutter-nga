package io.github.loshine.flutternga

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Handler
import android.view.Surface
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.PlaybackException
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.Timeline
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.HttpDataSource
import androidx.media3.exoplayer.source.MediaSource
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import io.flutter.view.TextureRegistry.SurfaceProducer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.mockito.ArgumentCaptor
import org.mockito.Mockito

@OptIn(UnstableApi::class)
class NgaVideoPlayerTest {

    // --- 1. Rotation & pixelWidthHeightRatio ---

    @Test
    fun rotationAndPixelWidthHeightRatioMatchVideoPlayerAndroidSpec() {
        // Anamorphic video with pixelWidthHeightRatio = 1.5 and surfaceProducer NOT handling rotation
        val rotated = VideoPlayerSupport.computeDisplayDimensionsAndRotation(
            rawWidth = 720,
            rawHeight = 480,
            pixelWidthHeightRatio = 1.5f,
            surfaceProducerHandlesCropAndRotation = false,
            videoFormatRotationDegrees = 90,
        )
        assertEquals(1080, rotated.width)
        assertEquals(480, rotated.height)
        assertEquals(90, rotated.rotationCorrection)

        // When surfaceProducer handles crop & rotation, rotationCorrection must be 0
        val handledBySurface = VideoPlayerSupport.computeDisplayDimensionsAndRotation(
            rawWidth = 1920,
            rawHeight = 1080,
            pixelWidthHeightRatio = 1.0f,
            surfaceProducerHandlesCropAndRotation = true,
            videoFormatRotationDegrees = 270,
        )
        assertEquals(1920, handledBySurface.width)
        assertEquals(1080, handledBySurface.height)
        assertEquals(0, handledBySurface.rotationCorrection)

        // Invalid rotation degrees (not in {0, 90, 180, 270}) must fall back to 0
        val invalidRotation = VideoPlayerSupport.computeDisplayDimensionsAndRotation(
            rawWidth = 640,
            rawHeight = 360,
            pixelWidthHeightRatio = 1.0f,
            surfaceProducerHandlesCropAndRotation = false,
            videoFormatRotationDegrees = 45,
        )
        assertEquals(0, invalidRotation.rotationCorrection)

        // Tiny positive ratio clamps width to at least 1 when width > 0 and height > 0
        val clampedWidth = VideoPlayerSupport.computeDisplayDimensionsAndRotation(
            rawWidth = 1,
            rawHeight = 100,
            pixelWidthHeightRatio = 0.1f,
            surfaceProducerHandlesCropAndRotation = false,
            videoFormatRotationDegrees = 180,
        )
        assertEquals(1, clampedWidth.width)
        assertEquals(180, clampedWidth.rotationCorrection)

        // Zero dimensions yield 0 rotationCorrection
        val zeroDims = VideoPlayerSupport.computeDisplayDimensionsAndRotation(
            rawWidth = 0,
            rawHeight = 0,
            pixelWidthHeightRatio = 2.0f,
            surfaceProducerHandlesCropAndRotation = false,
            videoFormatRotationDegrees = 90,
        )
        assertEquals(0, zeroDims.width)
        assertEquals(0, zeroDims.height)
        assertEquals(0, zeroDims.rotationCorrection)
    }

    // --- 2. Dynamic Audio Focus ---

    @Test
    fun wantsAudioFocusCalculationAndExoPlayerSync() {
        assertTrue(VideoPlayerSupport.computeWantsAudioFocus(mixWithOthers = false, volume = 1.0f))
        assertTrue(VideoPlayerSupport.computeWantsAudioFocus(mixWithOthers = false, volume = 0.01f))
        assertFalse(VideoPlayerSupport.computeWantsAudioFocus(mixWithOthers = false, volume = 0.0f))
        assertFalse(VideoPlayerSupport.computeWantsAudioFocus(mixWithOthers = true, volume = 1.0f))
        assertFalse(VideoPlayerSupport.computeWantsAudioFocus(mixWithOthers = false, volume = Float.NaN))

        val harness = InstanceHarness(mixWithOthers = false)
        // On create: wantsAudioFocus = true (mixWithOthers=false, initial volume=1.0)
        Mockito.verify(harness.exoPlayer).setAudioAttributes(anyAudioAttributes(), Mockito.eq(true))
        Mockito.verify(harness.exoPlayer).setHandleAudioBecomingNoisy(true)

        // Mute -> wantsAudioFocus = false
        harness.instance.setVolume(0.0)
        Mockito.verify(harness.exoPlayer).setAudioAttributes(anyAudioAttributes(), Mockito.eq(false))
        Mockito.verify(harness.exoPlayer).setHandleAudioBecomingNoisy(false)

        // Unmute & play -> wantsAudioFocus = true
        harness.instance.setVolume(0.5)
        harness.instance.play()
        Mockito.verify(harness.exoPlayer, Mockito.atLeast(2)).setAudioAttributes(anyAudioAttributes(), Mockito.eq(true))
        Mockito.verify(harness.exoPlayer, Mockito.atLeast(2)).setHandleAudioBecomingNoisy(true)

        // Dispose -> resets handleAudioFocus = false & handleAudioBecomingNoisy = false
        harness.instance.dispose()
        val order = Mockito.inOrder(harness.exoPlayer)
        order.verify(harness.exoPlayer).setAudioAttributes(anyAudioAttributes(), Mockito.eq(false))
        order.verify(harness.exoPlayer).setHandleAudioBecomingNoisy(false)
        order.verify(harness.exoPlayer).release()
    }

    @Test
    fun mixWithOthersNeverRequestsAudioFocusEvenAtFullVolume() {
        val harness = InstanceHarness(mixWithOthers = true)
        assertFalse(harness.instance.wantsAudioFocusForTesting())
        harness.instance.setVolume(1.0)
        harness.instance.play()
        Mockito.verify(harness.exoPlayer, Mockito.never()).setAudioAttributes(anyAudioAttributes(), Mockito.eq(true))
        Mockito.verify(harness.exoPlayer, Mockito.never()).setHandleAudioBecomingNoisy(true)
        harness.instance.dispose()
    }

    // --- 3. Two-Phase Protocol, Initialized Once-Only & Surface Recovery ---

    @Test
    fun twoPhaseProtocolEmitsNoEventsOnCreateAndEmitsInitializedOnceAcrossRecoveryAndSeek() {
        val harness = InstanceHarness(
            sourceType = VideoSourceType.FILE,
            uri = "file:///sdcard/sample.mp4",
        )
        // Create phase must not load media or emit any events
        assertTrue(harness.emittedEvents.isEmpty())
        Mockito.verify(harness.exoPlayer, Mockito.never()).prepare()
        Mockito.verify(harness.exoPlayer, Mockito.never()).setMediaSource(anyMediaSource())

        // Prepare phase attaches listener and calls prepare()
        harness.instance.prepare()
        Mockito.verify(harness.exoPlayer).setMediaSource(anyMediaSource())
        Mockito.verify(harness.exoPlayer).prepare()
        val listener = harness.captureListener()

        // Configure ExoPlayer state before STATE_READY
        Mockito.`when`(harness.exoPlayer.duration).thenReturn(12_500L)
        Mockito.`when`(harness.exoPlayer.bufferedPosition).thenReturn(4_000L)
        Mockito.`when`(harness.exoPlayer.videoSize).thenReturn(VideoSize(720, 1280, 1.0f))
        Mockito.`when`(harness.exoPlayer.videoFormatRotationDegrees).thenReturn(90)
        Mockito.`when`(harness.surfaceProducer.handlesCropAndRotation()).thenReturn(false)

        listener.onPlaybackStateChanged(Player.STATE_BUFFERING)
        listener.onPlaybackStateChanged(Player.STATE_READY)

        val initializedEvents = harness.emittedEvents.filter { it["type"] == "initialized" }
        assertEquals(1, initializedEvents.size)
        val initEvent = initializedEvents.first()
        assertEquals(harness.instance.playerId, initEvent["playerId"])
        assertEquals(harness.instance.generation, initEvent["generation"])
        assertEquals(12_500L, initEvent["durationMs"])
        assertEquals(720, initEvent["width"])
        assertEquals(1280, initEvent["height"])
        assertEquals(90, initEvent["rotationCorrection"])

        // Surface cleanup & recovery must NOT re-emit initialized or alter play state
        harness.instance.onSurfaceCleanup()
        Mockito.verify(harness.exoPlayer).setVideoSurface(null)

        val recoveredSurface = Mockito.mock(Surface::class.java)
        Mockito.`when`(harness.surfaceProducer.surface).thenReturn(recoveredSurface)
        harness.instance.onSurfaceAvailable()
        Mockito.verify(harness.exoPlayer).setVideoSurface(recoveredSurface)
        Mockito.verify(harness.exoPlayer, Mockito.never()).play()
        Mockito.verify(harness.exoPlayer, Mockito.never()).pause()

        // Re-entering STATE_READY after seek / surface recovery must NOT re-emit initialized
        harness.instance.seekTo(3_000L)
        listener.onPlaybackStateChanged(Player.STATE_BUFFERING)
        listener.onPlaybackStateChanged(Player.STATE_READY)
        assertEquals(1, harness.emittedEvents.count { it["type"] == "initialized" })

        // Verify bufferingStart / bufferingEnd pairing
        assertEquals(2, harness.emittedEvents.count { it["type"] == "bufferingStart" })
        assertEquals(2, harness.emittedEvents.count { it["type"] == "bufferingEnd" })
        harness.instance.dispose()
    }

    @Test
    fun initializedWaitsForTimelineWhenDurationIsUnset() {
        val harness = InstanceHarness(sourceType = VideoSourceType.FILE, uri = "file:///sdcard/a.mp4")
        harness.instance.prepare()
        val listener = harness.captureListener()

        Mockito.`when`(harness.exoPlayer.duration).thenReturn(C.TIME_UNSET)
        Mockito.`when`(harness.exoPlayer.playbackState).thenReturn(Player.STATE_READY)
        Mockito.`when`(harness.exoPlayer.videoSize).thenReturn(VideoSize(1280, 720))

        listener.onPlaybackStateChanged(Player.STATE_READY)
        assertEquals(0, harness.emittedEvents.count { it["type"] == "initialized" })

        // Timeline update supplies valid duration -> initialized emitted once with >=0 durationMs
        Mockito.`when`(harness.exoPlayer.duration).thenReturn(9_000L)
        listener.onTimelineChanged(Timeline.EMPTY, Player.TIMELINE_CHANGE_REASON_SOURCE_UPDATE)
        val initEvents = harness.emittedEvents.filter { it["type"] == "initialized" }
        assertEquals(1, initEvents.size)
        assertEquals(9_000L, initEvents.first()["durationMs"])
        harness.instance.dispose()
    }

    // --- 4. Completed, Looping & BufferingUpdate Payload Validation ---

    @Test
    fun completedAndLoopingAndBufferingUpdatePayloads() {
        val harness = InstanceHarness(sourceType = VideoSourceType.FILE, uri = "file:///sdcard/a.mp4")
        harness.instance.prepare()
        val listener = harness.captureListener()

        Mockito.`when`(harness.exoPlayer.duration).thenReturn(10_000L)
        Mockito.`when`(harness.exoPlayer.bufferedPosition).thenReturn(5_500L)
        Mockito.`when`(harness.exoPlayer.repeatMode).thenReturn(Player.REPEAT_MODE_OFF)

        listener.onPlaybackStateChanged(Player.STATE_READY)
        listener.onIsPlayingChanged(true)
        listener.onPlaybackStateChanged(Player.STATE_ENDED)

        assertEquals(1, harness.emittedEvents.count { it["type"] == "completed" })
        // Must NEVER call native seekTo on completion (preserve Exynos EOS rebuild in Dart)
        Mockito.verify(harness.exoPlayer, Mockito.never()).seekTo(Mockito.anyLong())

        val playingEvents = harness.emittedEvents.filter { it["type"] == "isPlayingStateUpdate" }
        assertEquals(1, playingEvents.size)
        assertEquals(true, playingEvents.first()["isPlaying"])

        val bufferingUpdates = harness.emittedEvents.filter { it["type"] == "bufferingUpdate" }
        assertTrue(bufferingUpdates.isNotEmpty())
        val ranges = bufferingUpdates.first()["ranges"] as List<*>
        assertEquals(1, ranges.size)
        val range = ranges.first() as List<*>
        assertEquals(0L, range[0])
        assertEquals(5_500L, range[1])

        // Looping uses REPEAT_MODE_ONE and does NOT emit completed
        harness.instance.setLooping(true)
        Mockito.verify(harness.exoPlayer).repeatMode = Player.REPEAT_MODE_ONE
        Mockito.`when`(harness.exoPlayer.repeatMode).thenReturn(Player.REPEAT_MODE_ONE)
        listener.onPlaybackStateChanged(Player.STATE_ENDED)
        assertEquals(1, harness.emittedEvents.count { it["type"] == "completed" })

        harness.instance.dispose()
    }

    // --- 5. Media Sources (Asset / File / ContentUri) & Plugin Two-Phase Create/Rollback ---

    @Test
    fun pluginCreateRollbackAndNonNetworkSourcesSkipCache() {
        val messenger = Mockito.mock(BinaryMessenger::class.java)
        val context = Mockito.mock(Context::class.java)
        Mockito.`when`(context.applicationContext).thenReturn(context)
        val textureRegistry = Mockito.mock(TextureRegistry::class.java)
        val failingProducer = Mockito.mock(SurfaceProducer::class.java)
        Mockito.`when`(failingProducer.id()).thenReturn(77L)
        Mockito.`when`(textureRegistry.createSurfaceProducer()).thenReturn(failingProducer)

        val plugin = NgaVideoPlayerPlugin(
            context = context,
            messenger = messenger,
            textureRegistry = textureRegistry,
            maxActiveInstances = 6,
            exoPlayerFactory = { throw IllegalStateException("decoder init boom") },
            mainHandler = Mockito.mock(Handler::class.java),
        )

        val errorResult = RecordingResult()
        plugin.onMethodCall(
            MethodCall(
                "create",
                mapOf(
                    "sourceType" to "network",
                    "uri" to "https://cdn.nga.cn/v.mp4",
                    "cacheKey" to "k1",
                    "mixWithOthers" to false,
                    "accountEpoch" to 0,
                ),
            ),
            errorResult,
        )
        assertTrue(errorResult.calledOnce)
        assertEquals("playback_failed", errorResult.errorCode)
        // SurfaceProducer must be rolled back on create failure
        Mockito.verify(failingProducer).release()
        assertEquals(0, plugin.activeInstanceCount())

        // Verify asset lookup builds asset:/// URI and skips cache/lease
        val goodProducer = Mockito.mock(SurfaceProducer::class.java)
        Mockito.`when`(goodProducer.id()).thenReturn(88L)
        Mockito.`when`(textureRegistry.createSurfaceProducer()).thenReturn(goodProducer)

        var capturedSourceRequest: VideoCreateRequest? = null
        val okPlugin = NgaVideoPlayerPlugin(
            context = context,
            messenger = messenger,
            textureRegistry = textureRegistry,
            maxActiveInstances = 6,
            exoPlayerFactory = { Mockito.mock(NgaExoPlayerAdapter::class.java) },
            mainHandler = Mockito.mock(Handler::class.java),
            assetLookup = { asset, pkg -> "flutter_assets/packages/$pkg/$asset" },
            instanceFactory = { appCtx, playerId, generation, accountEpoch, req, producer, exo, emit, onFail, onUse ->
                NgaVideoPlayerInstance(
                    appContext = appCtx,
                    playerId = playerId,
                    generation = generation,
                    accountEpoch = accountEpoch,
                    request = req,
                    surfaceProducer = producer,
                    exoPlayer = exo,
                    emitEvent = emit,
                    onDecoderInitFailure = onFail,
                    onUsageUpdated = onUse,
                    mainHandler = Mockito.mock(Handler::class.java),
                    assetLookup = { asset, pkg -> "flutter_assets/packages/$pkg/$asset" },
                    mediaSourceBuilder = { _, resolvedReq, _ ->
                        capturedSourceRequest = resolvedReq
                        Mockito.mock(MediaSource::class.java)
                    },
                )
            },
        )

        val createResult = RecordingResult()
        okPlugin.onMethodCall(
            MethodCall(
                "create",
                mapOf(
                    "sourceType" to "asset",
                    "asset" to "videos/intro.mp4",
                    "package" to "my_pkg",
                    "mixWithOthers" to true,
                    "accountEpoch" to 1,
                ),
            ),
            createResult,
        )
        assertNull(createResult.errorCode)
        val createdMap = createResult.successValue as Map<*, *>
        val pid = createdMap["playerId"] as Int
        val gen = createdMap["generation"] as Long
        assertEquals(88L, createdMap["textureId"])

        val prepareResult = RecordingResult()
        okPlugin.onMethodCall(
            MethodCall("prepare", mapOf("playerId" to pid, "generation" to gen)),
            prepareResult,
        )
        assertTrue(prepareResult.calledOnce)
        assertEquals(
            "asset:///flutter_assets/packages/my_pkg/videos/intro.mp4",
            capturedSourceRequest?.uri,
        )
        okPlugin.dispose()
    }

    // --- 6. Instance Cap LRU Eviction, Decoder Retry, TrimMemory & InvalidateAccount ---

    @Test
    fun instanceCapEvictsOldestPausedAndNeverCallsEventSinkError() {
        val harness = PluginHarness(maxActiveInstances = 3)
        val p1 = harness.createPlayer(accountEpoch = 1L) // oldest paused
        val p2 = harness.createPlayer(accountEpoch = 1L)
        val p3 = harness.createPlayer(accountEpoch = 1L)

        // Touch p1 by playing and pausing, so p2 becomes oldest paused
        harness.playPlayer(p1.first, p1.second)
        harness.pausePlayer(p1.first, p1.second)
        // p3 stays playing (not paused)
        harness.playPlayer(p3.first, p3.second)

        assertEquals(3, harness.plugin.activeInstanceCount())

        // Creating 4th instance must evict p2 (oldest paused) and keep p1 & p3
        val p4 = harness.createPlayer(accountEpoch = 1L)
        assertEquals(3, harness.plugin.activeInstanceCount())
        assertFalse(harness.plugin.hasActiveInstance(p2.first))
        assertTrue(harness.plugin.hasActiveInstance(p1.first))
        assertTrue(harness.plugin.hasActiveInstance(p3.first))
        assertTrue(harness.plugin.hasActiveInstance(p4.first))

        // Eviction must notify via EventSink.success (NEVER EventSink.error)
        Mockito.verify(harness.eventSink, Mockito.never())
            .error(Mockito.any(), Mockito.any(), Mockito.any())
        assertTrue(
            harness.emittedEvents.any {
                it["playerId"] == p2.first &&
                    it["generation"] == p2.second &&
                    it["type"] == "error" &&
                    it["code"] == "playback_failed"
            },
        )

        // trimMemory evicts all paused instances (p1, p4) while keeping playing p3
        harness.plugin.trimMemory()
        assertEquals(1, harness.plugin.activeInstanceCount())
        assertTrue(harness.plugin.hasActiveInstance(p3.first))
        assertFalse(harness.plugin.hasActiveInstance(p1.first))
        assertFalse(harness.plugin.hasActiveInstance(p4.first))

        // init() clears remaining instances and increments generation
        val initRes = RecordingResult()
        harness.plugin.onMethodCall(MethodCall("init", null), initRes)
        assertTrue(initRes.calledOnce)
        assertEquals(0, harness.plugin.activeInstanceCount())
        val p5 = harness.createPlayer(accountEpoch = 1L)
        assertTrue(p5.second > p4.second)

        harness.plugin.dispose()
    }

    @Test
    fun decoderInitFailureEvictsPausedInstanceAndRetriesOnce() {
        val harness = PluginHarness(maxActiveInstances = 6)
        val pausedOld = harness.createPlayer(accountEpoch = 1L)
        val failing = harness.createPlayer(accountEpoch = 1L)

        harness.preparePlayer(failing.first, failing.second)
        val exo = harness.exoPlayersById[failing.first]!!
        val listener = captureListenerFrom(exo)

        val decoderError = PlaybackException(
            "decoder init failed",
            null,
            PlaybackException.ERROR_CODE_DECODER_INIT_FAILED,
        )
        // First failure: evicts pausedOld and retries exoPlayer.prepare() once (no error emitted yet)
        listener.onPlayerError(decoderError)
        assertFalse(harness.plugin.hasActiveInstance(pausedOld.first))
        Mockito.verify(exo, Mockito.times(2)).prepare()
        assertTrue(harness.emittedEvents.none { it["playerId"] == failing.first && it["type"] == "error" })

        // Second failure: already retried once, emits unsupported_format error
        listener.onPlayerError(decoderError)
        assertTrue(
            harness.emittedEvents.any {
                it["playerId"] == failing.first &&
                    it["type"] == "error" &&
                    it["code"] == "unsupported_format"
            },
        )
        harness.plugin.dispose()
    }

    @Test
    fun invalidateAccountDisposesOlderEpochInstancesAndRejectsStaleCreate() {
        val harness = PluginHarness(maxActiveInstances = 6)
        val old1 = harness.createPlayer(accountEpoch = 1L)
        val old2 = harness.createPlayer(accountEpoch = 2L)
        val current = harness.createPlayer(accountEpoch = 3L)

        val res = RecordingResult()
        harness.plugin.onMethodCall(
            MethodCall("invalidateAccount", mapOf("accountEpoch" to 3)),
            res,
        )
        assertTrue(res.calledOnce)

        assertFalse(harness.plugin.hasActiveInstance(old1.first))
        assertFalse(harness.plugin.hasActiveInstance(old2.first))
        assertTrue(harness.plugin.hasActiveInstance(current.first))

        // SurfaceProducers for old instances were released
        Mockito.verify(harness.producersById[old1.first]!!).release()
        Mockito.verify(harness.producersById[old2.first]!!).release()
        Mockito.verify(harness.producersById[current.first]!!, Mockito.never()).release()

        // Account changed errors emitted cleanly via success map (no raw URLs, no eventSink.error)
        assertTrue(
            harness.emittedEvents.any {
                it["playerId"] == old1.first &&
                    it["generation"] == old1.second &&
                    it["type"] == "error" &&
                    it["code"] == "account_changed"
            },
        )
        Mockito.verify(harness.eventSink, Mockito.never())
            .error(Mockito.any(), Mockito.any(), Mockito.any())

        // Stale create with accountEpoch < 3 must be rejected
        val staleCreate = RecordingResult()
        harness.plugin.onMethodCall(
            MethodCall(
                "create",
                mapOf(
                    "sourceType" to "file",
                    "uri" to "file:///sdcard/stale.mp4",
                    "mixWithOthers" to false,
                    "accountEpoch" to 2,
                ),
            ),
            staleCreate,
        )
        assertEquals("account_changed", staleCreate.errorCode)
        harness.plugin.dispose()
    }

    // --- 7. Error Mapping & Credential/URL Sanitization ---

    @Test
    fun errorMappingHandlesHttpStatusAndSanitizesPayloads() {
        val secretUrl = "https://cdn.nga.cn/video.mp4?token=TOP_SECRET&Cookie=abc"
        val spec = DataSpec.Builder().setUri(Mockito.mock(Uri::class.java)).build()

        val err403 = PlaybackException(
            "failed $secretUrl",
            HttpDataSource.InvalidResponseCodeException(
                403,
                "Forbidden $secretUrl",
                null,
                emptyMap(),
                spec,
                ByteArray(0),
            ),
            PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS,
        )
        val mapped403 = VideoPlayerSupport.mapPlaybackException(err403)
        assertEquals("forbidden", mapped403.code)
        assertEquals(403, mapped403.httpStatus)

        val err404 = PlaybackException(
            "not found",
            HttpDataSource.InvalidResponseCodeException(
                404,
                "Not Found",
                null,
                emptyMap(),
                spec,
                ByteArray(0),
            ),
            PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS,
        )
        val mapped404 = VideoPlayerSupport.mapPlaybackException(err404)
        assertEquals("not_found", mapped404.code)
        assertEquals(404, mapped404.httpStatus)

        val errHtml = PlaybackException(
            "html $secretUrl",
            InvalidPlayerContentException("html", spec),
            PlaybackException.ERROR_CODE_IO_INVALID_HTTP_CONTENT_TYPE,
        )
        assertEquals("invalid_content", VideoPlayerSupport.mapPlaybackException(errHtml).code)

        val payload = VideoPlayerSupport.buildErrorEvent(
            playerId = 9,
            generation = 4L,
            code = mapped403.code,
            httpStatus = mapped403.httpStatus,
        )
        assertEquals(9, payload["playerId"])
        assertEquals(4L, payload["generation"])
        assertEquals("error", payload["type"])
        assertEquals("forbidden", payload["code"])
        assertEquals(403, payload["httpStatus"])
        assertFalse(payload.containsKey("message"))
        assertFalse(payload.values.joinToString().contains("TOP_SECRET"))
    }

    @Test
    fun remainingChannelCommandsValidationAndPlayingCapRejection() {
        val harness = PluginHarness(maxActiveInstances = 6)
        // Create 6 actively playing instances
        val playing = (1..6).map { idx ->
            val created = harness.createPlayer(accountEpoch = 1L)
            harness.playPlayer(created.first, created.second)
            created
        }
        assertEquals(6, harness.plugin.activeInstanceCount())

        // 7th create fails cleanly without evicting actively playing instances
        val rejected = RecordingResult()
        harness.plugin.onMethodCall(
            MethodCall(
                "create",
                mapOf(
                    "sourceType" to "contentUri",
                    "uri" to "content://media/external/video/media/12",
                    "mixWithOthers" to false,
                    "accountEpoch" to 1,
                ),
            ),
            rejected,
        )
        assertEquals("playback_failed", rejected.errorCode)
        assertEquals(6, harness.plugin.activeInstanceCount())
        for (p in playing) {
            assertTrue(harness.plugin.hasActiveInstance(p.first))
        }

        // Pause one instance, then contentUri create succeeds by evicting that paused instance
        harness.pausePlayer(playing.first().first, playing.first().second)
        val contentCreate = RecordingResult()
        harness.plugin.onMethodCall(
            MethodCall(
                "create",
                mapOf(
                    "sourceType" to "contentUri",
                    "uri" to "content://media/external/video/media/12",
                    "mixWithOthers" to true,
                    "accountEpoch" to 1,
                ),
            ),
            contentCreate,
        )
        assertNull(contentCreate.errorCode)
        assertFalse(harness.plugin.hasActiveInstance(playing.first().first))

        val createdMap = contentCreate.successValue as Map<*, *>
        val cid = createdMap["playerId"] as Int
        val cgen = createdMap["generation"] as Long

        // getPosition sanitizes negative/UNSET and returns positive ms
        val exo = harness.exoPlayersById[cid]!!
        Mockito.`when`(exo.currentPosition).thenReturn(C.TIME_UNSET)
        val posUnset = RecordingResult()
        harness.plugin.onMethodCall(
            MethodCall("getPosition", mapOf("playerId" to cid, "generation" to cgen)),
            posUnset,
        )
        assertEquals(0L, posUnset.successValue)

        Mockito.`when`(exo.currentPosition).thenReturn(4_321L)
        val posValid = RecordingResult()
        harness.plugin.onMethodCall(
            MethodCall("getPosition", mapOf("playerId" to cid, "generation" to cgen)),
            posValid,
        )
        assertEquals(4_321L, posValid.successValue)

        // setPlaybackSpeed, setPreventsDisplaySleepDuringVideoPlayback, setMixWithOthers
        val speedRes = RecordingResult()
        harness.plugin.onMethodCall(
            MethodCall("setPlaybackSpeed", mapOf("playerId" to cid, "generation" to cgen, "speed" to 1.5)),
            speedRes,
        )
        assertTrue(speedRes.calledOnce)
        Mockito.verify(exo).playbackParameters = PlaybackParameters(1.5f)

        val sleepRes = RecordingResult()
        harness.plugin.onMethodCall(
            MethodCall(
                "setPreventsDisplaySleepDuringVideoPlayback",
                mapOf("playerId" to cid, "generation" to cgen, "prevents" to true),
            ),
            sleepRes,
        )
        assertTrue(sleepRes.calledOnce)
        assertTrue(harness.plugin.getInstanceForTesting(cid)!!.preventsDisplaySleepForTesting())

        val mixRes = RecordingResult()
        harness.plugin.onMethodCall(MethodCall("setMixWithOthers", mapOf("mixWithOthers" to true)), mixRes)
        assertTrue(mixRes.calledOnce)

        // Dispose twice is idempotent; prepare after dispose replies playback_failed
        val dispose1 = RecordingResult()
        harness.plugin.onMethodCall(MethodCall("dispose", mapOf("playerId" to cid, "generation" to cgen)), dispose1)
        val dispose2 = RecordingResult()
        harness.plugin.onMethodCall(MethodCall("dispose", mapOf("playerId" to cid, "generation" to cgen)), dispose2)
        assertTrue(dispose1.calledOnce)
        assertTrue(dispose2.calledOnce)

        val prepareAfterDispose = RecordingResult()
        harness.plugin.onMethodCall(MethodCall("prepare", mapOf("playerId" to cid, "generation" to cgen)), prepareAfterDispose)
        assertEquals("playback_failed", prepareAfterDispose.errorCode)

        // Invalid network URI or missing cacheKey rejected cleanly
        val badNetwork = RecordingResult()
        harness.plugin.onMethodCall(
            MethodCall(
                "create",
                mapOf(
                    "sourceType" to "network",
                    "uri" to "ftp://cdn.nga.cn/v.mp4",
                    "cacheKey" to "k",
                    "mixWithOthers" to false,
                    "accountEpoch" to 1,
                ),
            ),
            badNetwork,
        )
        assertEquals("invalid_content", badNetwork.errorCode)

        val unknownMethod = RecordingResult()
        harness.plugin.onMethodCall(MethodCall("unknownMethod", null), unknownMethod)
        assertEquals("NOT_IMPLEMENTED", unknownMethod.errorCode)

        harness.plugin.dispose()
    }

    @Test
    fun bufferingUpdateClampsAndDeduplicatesRanges() {
        val harness = InstanceHarness(sourceType = VideoSourceType.FILE, uri = "file:///sdcard/b.mp4")
        harness.instance.prepare()
        val listener = harness.captureListener()

        // Negative / TIME_UNSET bufferedPosition clamps to 0L
        Mockito.`when`(harness.exoPlayer.duration).thenReturn(8_000L)
        Mockito.`when`(harness.exoPlayer.bufferedPosition).thenReturn(C.TIME_UNSET)
        listener.onPlaybackStateChanged(Player.STATE_BUFFERING)

        // Duplicate 0L must not emit another bufferingUpdate
        Mockito.`when`(harness.exoPlayer.bufferedPosition).thenReturn(-500L)
        listener.onPlaybackStateChanged(Player.STATE_READY)
        val updates1 = harness.emittedEvents.filter { it["type"] == "bufferingUpdate" }
        assertEquals(1, updates1.size)
        assertEquals(listOf(listOf(0L, 0L)), updates1.first()["ranges"])

        // Buffered beyond duration clamps to durationMs
        Mockito.`when`(harness.exoPlayer.bufferedPosition).thenReturn(12_000L)
        listener.onPlaybackStateChanged(Player.STATE_ENDED)
        val updates2 = harness.emittedEvents.filter { it["type"] == "bufferingUpdate" }
        assertEquals(2, updates2.size)
        assertEquals(listOf(listOf(0L, 8_000L)), updates2.last()["ranges"])

        harness.instance.dispose()
    }

    // --- Test Harnesses ---

    private fun anyAudioAttributes(): AudioAttributes {
        Mockito.any<AudioAttributes>()
        return AudioAttributes.DEFAULT
    }

    private fun anyMediaSource(): MediaSource {
        Mockito.any<MediaSource>()
        return DUMMY_MEDIA_SOURCE
    }

    private class RecordingResult : MethodChannel.Result {
        var calledOnce = false
            private set
        var successValue: Any? = null
            private set
        var errorCode: String? = null
            private set

        override fun success(result: Any?) {
            check(!calledOnce) { "MethodChannel.Result replied more than once" }
            calledOnce = true
            successValue = result
        }

        override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) {
            check(!calledOnce) { "MethodChannel.Result replied more than once" }
            calledOnce = true
            this.errorCode = errorCode
        }

        override fun notImplemented() {
            check(!calledOnce) { "MethodChannel.Result replied more than once" }
            calledOnce = true
            errorCode = "NOT_IMPLEMENTED"
        }
    }

    private class InstanceHarness(
        sourceType: VideoSourceType = VideoSourceType.FILE,
        uri: String = "file:///sdcard/test.mp4",
        mixWithOthers: Boolean = false,
    ) {
        val context: Context = Mockito.mock(Context::class.java).also {
            Mockito.`when`(it.applicationContext).thenReturn(it)
        }
        val surfaceProducer: SurfaceProducer = Mockito.mock(SurfaceProducer::class.java).also {
            Mockito.`when`(it.id()).thenReturn(42L)
            Mockito.`when`(it.surface).thenReturn(Mockito.mock(Surface::class.java))
        }
        val exoPlayer: NgaExoPlayerAdapter = Mockito.mock(NgaExoPlayerAdapter::class.java).also {
            Mockito.`when`(it.videoSize).thenReturn(VideoSize(1280, 720))
        }
        val mainHandler: Handler = Mockito.mock(Handler::class.java)
        val emittedEvents = ArrayList<Map<String, Any>>()

        val instance = NgaVideoPlayerInstance(
            appContext = context,
            playerId = 1,
            generation = 10L,
            accountEpoch = 1L,
            request = VideoCreateRequest(
                sourceType = sourceType,
                uri = uri,
                asset = null,
                packageName = null,
                cacheKey = if (sourceType == VideoSourceType.NETWORK) "cache_key_1" else null,
                headers = emptyMap(),
                allowedCredentialDomains = emptyList(),
                allowedCredentialExactHosts = emptyList(),
                mimeType = null,
                formatHint = null,
                mixWithOthers = mixWithOthers,
                accountEpoch = 1L,
            ),
            surfaceProducer = surfaceProducer,
            exoPlayer = exoPlayer,
            emitEvent = { emittedEvents.add(it) },
            onDecoderInitFailure = { false },
            onUsageUpdated = {},
            mainHandler = mainHandler,
            mediaSourceBuilder = { _, _, _ -> Mockito.mock(MediaSource::class.java) },
        )

        fun captureListener(): Player.Listener = captureListenerFrom(exoPlayer)
    }

    private companion object {
        val DUMMY_LISTENER = object : Player.Listener {}
        val DUMMY_MEDIA_SOURCE: MediaSource = Mockito.mock(MediaSource::class.java)

        fun captureListenerFrom(exoPlayer: NgaExoPlayerAdapter): Player.Listener {
            val captor = ArgumentCaptor.forClass(Player.Listener::class.java)
            Mockito.verify(exoPlayer).addListener(run { captor.capture(); DUMMY_LISTENER })
            return captor.value
        }
    }

    private class PluginHarness(maxActiveInstances: Int) {
        val context: Context = Mockito.mock(Context::class.java).also {
            Mockito.`when`(it.applicationContext).thenReturn(it)
        }
        val messenger: BinaryMessenger = Mockito.mock(BinaryMessenger::class.java)
        val textureRegistry: TextureRegistry = Mockito.mock(TextureRegistry::class.java)
        val eventSink: EventChannel.EventSink = Mockito.mock(EventChannel.EventSink::class.java)
        val emittedEvents = ArrayList<Map<String, Any>>()
        val exoPlayersById = HashMap<Int, NgaExoPlayerAdapter>()
        val producersById = HashMap<Int, SurfaceProducer>()

        private var nextTextureId = 100L
        private var lastCreatedExo: NgaExoPlayerAdapter? = null

        val plugin: NgaVideoPlayerPlugin

        init {
            Mockito.`when`(textureRegistry.createSurfaceProducer()).thenAnswer {
                val tid = nextTextureId++
                Mockito.mock(SurfaceProducer::class.java).also { producer ->
                    Mockito.`when`(producer.id()).thenReturn(tid)
                    Mockito.`when`(producer.surface).thenReturn(Mockito.mock(Surface::class.java))
                }
            }
            Mockito.doAnswer { inv ->
                @Suppress("UNCHECKED_CAST")
                val map = inv.arguments[0] as Map<String, Any>
                emittedEvents.add(map)
                null
            }.`when`(eventSink).success(Mockito.any())

            plugin = NgaVideoPlayerPlugin(
                context = context,
                messenger = messenger,
                textureRegistry = textureRegistry,
                maxActiveInstances = maxActiveInstances,
                exoPlayerFactory = {
                    Mockito.mock(NgaExoPlayerAdapter::class.java).also { exo ->
                        lastCreatedExo = exo
                    }
                },
                mainHandler = Mockito.mock(Handler::class.java),
                instanceFactory = { appCtx, playerId, generation, accountEpoch, req, producer, exo, emit, onFail, onUse ->
                    exoPlayersById[playerId] = exo
                    producersById[playerId] = producer
                    NgaVideoPlayerInstance(
                        appContext = appCtx,
                        playerId = playerId,
                        generation = generation,
                        accountEpoch = accountEpoch,
                        request = req,
                        surfaceProducer = producer,
                        exoPlayer = exo,
                        emitEvent = emit,
                        onDecoderInitFailure = onFail,
                        onUsageUpdated = onUse,
                        mainHandler = Mockito.mock(Handler::class.java),
                        mediaSourceBuilder = { _, _, _ -> Mockito.mock(MediaSource::class.java) },
                    )
                },
            )
            plugin.onListen(null, eventSink)
        }

        fun createPlayer(accountEpoch: Long): Pair<Int, Long> {
            val res = RecordingResult()
            plugin.onMethodCall(
                MethodCall(
                    "create",
                    mapOf(
                        "sourceType" to "file",
                        "uri" to "file:///sdcard/video.mp4",
                        "mixWithOthers" to false,
                        "accountEpoch" to accountEpoch,
                    ),
                ),
                res,
            )
            assertNull(res.errorCode)
            val map = res.successValue as Map<*, *>
            return (map["playerId"] as Int) to (map["generation"] as Long)
        }

        fun preparePlayer(playerId: Int, generation: Long) {
            val res = RecordingResult()
            plugin.onMethodCall(
                MethodCall("prepare", mapOf("playerId" to playerId, "generation" to generation)),
                res,
            )
            assertNull(res.errorCode)
        }

        fun playPlayer(playerId: Int, generation: Long) {
            val res = RecordingResult()
            plugin.onMethodCall(
                MethodCall("play", mapOf("playerId" to playerId, "generation" to generation)),
                res,
            )
            assertNull(res.errorCode)
        }

        fun pausePlayer(playerId: Int, generation: Long) {
            val res = RecordingResult()
            plugin.onMethodCall(
                MethodCall("pause", mapOf("playerId" to playerId, "generation" to generation)),
                res,
            )
            assertNull(res.errorCode)
        }
    }

    // --- 14. Android PiP 宽高比钳制与生命周期状态机 ---

    @Test
    fun pipAspectRatioClampsToAndroidSafeBounds() {
        assertEquals(16 to 9, NgaVideoPipMath.clampAspectRatio(0, 0))
        assertEquals(16 to 9, NgaVideoPipMath.clampAspectRatio(-100, 100))
        assertEquals(239 to 100, NgaVideoPipMath.clampAspectRatio(4000, 1000))
        assertEquals(100 to 239, NgaVideoPipMath.clampAspectRatio(1000, 4000))

        val (w, h) = NgaVideoPipMath.clampAspectRatio(1280, 720)
        assertEquals(1778, w)
        assertEquals(1000, h)
    }

    @Test
    fun pipStateMachineDistinguishesRestoreVsCloseAndAutoEnter() {
        val sm = NgaVideoPipStateMachine()

        // 1. 退后台自动进入并由系统放大还原（未触发 onStop）
        sm.updateAutoEnterConfig(
            enabled = true,
            playerId = 7,
            width = 1920,
            height = 1080,
            isPlaying = true,
        )
        assertTrue(sm.shouldEnterOnUserLeaveHint())
        val autoEntered = sm.onPictureInPictureModeChanged(true)!!
        assertTrue(autoEntered.active)
        assertEquals("entered", autoEntered.reason)
        assertEquals(7, autoEntered.playerId)
        assertEquals(7, sm.currentProtectedPlayerId())

        val restored = sm.onPictureInPictureModeChanged(false)!!
        assertFalse(restored.active)
        assertEquals("restored", restored.reason)
        assertEquals(7, restored.playerId)
        assertNull(sm.currentProtectedPlayerId())
        sm.onActivityResume()
        assertNull(sm.onActivityStop())

        // 2. 手动进入后支持热替换 playerId（如播完重建），且 onStop 先于退窗回调立即发 closed
        sm.prepareManualEnter(playerId = 9, width = 720, height = 1280, isPlaying = true)
        assertTrue(sm.onPictureInPictureModeChanged(true)!!.active)
        assertTrue(sm.updatePlaybackState(playerId = 9, isPlaying = false, width = null, height = null))
        assertFalse(sm.isPlaying)
        assertTrue(
            sm.updatePlaybackState(
                playerId = 12,
                isPlaying = true,
                width = 1280,
                height = 720,
                replaceActivePlayer = true,
            ),
        )
        assertEquals(12, sm.activePlayerId)
        assertEquals(12, sm.currentProtectedPlayerId())
        assertTrue(sm.isPlaying)

        val closed = sm.onActivityStop()!!
        assertFalse(closed.active)
        assertEquals("closed", closed.reason)
        assertEquals(12, closed.playerId)
        // 紧随其后的重复退窗回调应被抑制
        assertNull(sm.onPictureInPictureModeChanged(false))

        // 3. 若系统先触发 onPictureInPictureModeChanged(false) 再触发 onStop（未 onResume）也补发 closed
        sm.prepareManualEnter(playerId = 15, width = 1280, height = 720, isPlaying = true)
        assertTrue(sm.onPictureInPictureModeChanged(true)!!.active)
        assertEquals("restored", sm.onPictureInPictureModeChanged(false)!!.reason)
        val lateClosed = sm.onActivityStop()!!
        assertEquals("closed", lateClosed.reason)
        assertEquals(15, lateClosed.playerId)

        // 4. onUserLeaveHint 兜底进入期间防止重复重入，失败后恢复可再次兜底
        sm.updateAutoEnterConfig(
            enabled = true,
            playerId = 21,
            width = 1280,
            height = 720,
            isPlaying = true,
        )
        assertTrue(sm.shouldEnterOnUserLeaveHint())
        sm.prepareManualEnter(playerId = 21, width = 1280, height = 720, isPlaying = true)
        assertFalse(sm.shouldEnterOnUserLeaveHint())
        sm.onManualEnterFailed()
        assertTrue(sm.shouldEnterOnUserLeaveHint())
    }

    @Test
    fun protectedPipPlayerIsSkippedDuringEviction() {
        val harness = PluginHarness(maxActiveInstances = 2)
        val (id1, gen1) = harness.createPlayer(accountEpoch = 1L)
        harness.preparePlayer(id1, gen1)
        harness.pausePlayer(id1, gen1)
        harness.plugin.protectedPipPlayerId = id1

        val (id2, gen2) = harness.createPlayer(accountEpoch = 1L)
        harness.preparePlayer(id2, gen2)
        harness.pausePlayer(id2, gen2)

        // 创建第 3 个实例时超过 maxActive=2，只能淘汰 id2，受 PiP 保护的 id1 必须保留
        val (id3, _) = harness.createPlayer(accountEpoch = 1L)
        assertTrue(harness.plugin.hasActiveInstance(id1))
        assertFalse(harness.plugin.hasActiveInstance(id2))
        assertTrue(harness.plugin.hasActiveInstance(id3))
    }

    @Test
    fun pipRemoteActionsRequireActivePipModeAndAllowlistedAction() {
        val sm = NgaVideoPipStateMachine()

        // 未进入 PiP 模式时，即使存在 candidate 或 prepareManualEnter，也必须拒绝广播动作
        sm.updateAutoEnterConfig(enabled = true, playerId = 5, width = 1280, height = 720, isPlaying = true)
        assertNull(sm.buildValidatedRemoteActionPayload("togglePlayPause"))

        sm.prepareManualEnter(playerId = 5, width = 1280, height = 720, isPlaying = true)
        assertNull("inPipMode 为 false 时不得转发 RemoteAction", sm.buildValidatedRemoteActionPayload("togglePlayPause"))

        // 进入 PiP 模式后，仅白名单动作放行，非白名单/空动作一律拒绝
        assertNotNull(sm.onPictureInPictureModeChanged(true))
        for (allowed in listOf("togglePlayPause", "seekBackward", "seekForward")) {
            val payload = sm.buildValidatedRemoteActionPayload(allowed)
            assertNotNull("白名单动作 $allowed 应放行", payload)
            assertEquals("pipAction", payload!!["type"])
            assertEquals(allowed, payload["action"])
            assertEquals(5, payload["playerId"])
        }
        assertNull(sm.buildValidatedRemoteActionPayload("arbitraryAction"))
        assertNull(sm.buildValidatedRemoteActionPayload(""))
        assertNull(sm.buildValidatedRemoteActionPayload(null))

        // 退出 PiP 模式后再次拒绝
        assertNotNull(sm.onPictureInPictureModeChanged(false))
        assertNull(sm.buildValidatedRemoteActionPayload("togglePlayPause"))

        // 端到端验证 NgaVideoPipController.actionReceiver 广播过滤
        val activity = Mockito.mock(Activity::class.java)
        val appContext = Mockito.mock(Context::class.java)
        val pm = Mockito.mock(PackageManager::class.java)
        Mockito.`when`(activity.applicationContext).thenReturn(appContext)
        Mockito.`when`(appContext.packageManager).thenReturn(pm)
        val messenger = Mockito.mock(BinaryMessenger::class.java)
        val emitted = ArrayList<Map<*, *>>()
        val eventSink = Mockito.mock(EventChannel.EventSink::class.java)
        Mockito.doAnswer { inv ->
            emitted.add(inv.arguments[0] as Map<*, *>)
            null
        }.`when`(eventSink).success(Mockito.any())

        val controller = NgaVideoPipController(activity, messenger)
        controller.onListen(null, eventSink)

        fun mockActionIntent(intentAction: String, extraAction: String?): Intent =
            Mockito.mock(Intent::class.java).also {
                Mockito.`when`(it.action).thenReturn(intentAction)
                Mockito.`when`(it.getStringExtra(NgaVideoPipController.EXTRA_ACTION)).thenReturn(extraAction)
            }

        // 不在 PiP 模式 -> 丢弃
        controller.onActionBroadcastForTesting(
            mockActionIntent(NgaVideoPipController.ACTION_PIP_CONTROL, "togglePlayPause"),
        )
        assertTrue(emitted.isEmpty())

        // 模拟通过自动进入进入 PiP 模式（activePlayerId = 33, inPipMode = true）
        controller.onMethodCall(
            MethodCall(
                "setAutoEnterConfig",
                mapOf(
                    "enabled" to true,
                    "playerId" to 33,
                    "width" to 1280,
                    "height" to 720,
                    "isPlaying" to true,
                ),
            ),
            RecordingResult(),
        )
        controller.onPictureInPictureModeChanged(true)
        emitted.clear()

        // 非法 Intent action 或非白名单动作 -> 丢弃
        controller.onActionBroadcastForTesting(
            mockActionIntent("other.ACTION", "togglePlayPause"),
        )
        controller.onActionBroadcastForTesting(
            mockActionIntent(NgaVideoPipController.ACTION_PIP_CONTROL, "hackSeek"),
        )
        assertTrue(emitted.isEmpty())

        // 合法白名单动作 -> 转发给 Flutter 且附带 playerId
        controller.onActionBroadcastForTesting(
            mockActionIntent(NgaVideoPipController.ACTION_PIP_CONTROL, "seekForward"),
        )
        assertEquals(1, emitted.size)
        assertEquals("pipAction", emitted.first()["type"])
        assertEquals("seekForward", emitted.first()["action"])
        assertEquals(33, emitted.first()["playerId"])

        controller.dispose()
    }

    @Test
    fun bufferingTickerStopsWhenPausedAndIdleAndRestartsOnLoadingPlayOrSeek() {
        val harness = InstanceHarness(sourceType = VideoSourceType.FILE, uri = "file:///sdcard/long.mp4")
        val postedRunnables = ArrayList<Runnable>()
        Mockito.`when`(harness.mainHandler.postDelayed(Mockito.any(), Mockito.anyLong())).thenAnswer { inv ->
            postedRunnables.add(inv.arguments[0] as Runnable)
            true
        }

        harness.instance.prepare()
        val listener = harness.captureListener()

        // 长视频未缓冲完：先处于暂停但仍在后台预缓冲（isLoading = true）
        Mockito.`when`(harness.exoPlayer.playbackState).thenReturn(Player.STATE_READY)
        Mockito.`when`(harness.exoPlayer.duration).thenReturn(600_000L)
        Mockito.`when`(harness.exoPlayer.bufferedPosition).thenReturn(30_000L)
        Mockito.`when`(harness.exoPlayer.playWhenReady).thenReturn(false)
        Mockito.`when`(harness.exoPlayer.isPlaying).thenReturn(false)
        Mockito.`when`(harness.exoPlayer.isLoading).thenReturn(true)

        listener.onPlaybackStateChanged(Player.STATE_READY)
        assertTrue(harness.instance.isBufferingTickerScheduledForTesting())
        assertEquals(1, postedRunnables.size)

        // isLoading = true 时执行一次 ticker 仍应继续调度
        postedRunnables.removeAt(0).run()
        assertTrue(harness.instance.isBufferingTickerScheduledForTesting())
        assertEquals(1, postedRunnables.size)

        // 暂停且不再加载（!playWhenReady && !isPlaying && !isLoading）-> ticker 触发后停止续约
        Mockito.`when`(harness.exoPlayer.isLoading).thenReturn(false)
        postedRunnables.removeAt(0).run()
        assertFalse(harness.instance.isBufferingTickerScheduledForTesting())
        assertTrue(postedRunnables.isEmpty())

        // onIsLoadingChanged(true) 重新拉起 ticker；onIsLoadingChanged(false) 立即取消
        Mockito.`when`(harness.exoPlayer.isLoading).thenReturn(true)
        listener.onIsLoadingChanged(true)
        assertTrue(harness.instance.isBufferingTickerScheduledForTesting())

        Mockito.`when`(harness.exoPlayer.isLoading).thenReturn(false)
        listener.onIsLoadingChanged(false)
        assertFalse(harness.instance.isBufferingTickerScheduledForTesting())

        // play() 重新拉起 ticker
        Mockito.`when`(harness.exoPlayer.playWhenReady).thenReturn(true)
        harness.instance.play()
        assertTrue(harness.instance.isBufferingTickerScheduledForTesting())

        // 暂停且不加载后取消，随后 seekTo() 重新拉起 ticker
        Mockito.`when`(harness.exoPlayer.playWhenReady).thenReturn(false)
        harness.instance.pause()
        assertFalse(harness.instance.isBufferingTickerScheduledForTesting())

        harness.instance.seekTo(120_000L)
        assertTrue(harness.instance.isBufferingTickerScheduledForTesting())

        harness.instance.dispose()
    }
}
