package io.github.loshine.flutternga

import android.net.Uri
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.PlaybackException
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.BaseDataSource
import androidx.media3.datasource.DataSink
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSourceException
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.cache.Cache
import androidx.media3.datasource.cache.CacheSpan
import androidx.media3.datasource.cache.ContentMetadata
import androidx.media3.datasource.cache.ContentMetadataMutations
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.mockito.Mockito
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL
import java.nio.file.Files
import java.util.NavigableSet
import java.util.TreeSet

@OptIn(UnstableApi::class)
class PlayerCacheAndHttpTest {

    // --- 1. PlayerCachePolicy ---

    @Test
    fun policyBudgetsAndIsolationMatchSpec() {
        assertEquals("player_cache/v1", PlayerCachePolicy.CACHE_DIR_RELATIVE)
        assertEquals(512L * 1024L * 1024L, PlayerCachePolicy.MAX_DISK_CACHE_BYTES)
        assertEquals(16 * 1024 * 1024, PlayerCachePolicy.MAX_MEMORY_CACHE_BYTES)
        assertEquals(4 * 1024 * 1024, PlayerCachePolicy.MAX_MEMORY_ENTRY_BYTES)

        assertEquals(64L * 1024L * 1024L, PlayerCachePolicy.AUDIO.maxSingleFileBytes)
        assertTrue(PlayerCachePolicy.AUDIO.useMemoryCache)

        assertEquals(100L * 1024L * 1024L, PlayerCachePolicy.VIDEO.maxSingleFileBytes)
        assertFalse(PlayerCachePolicy.VIDEO.useMemoryCache)
    }

    // --- 2. CacheLease & CacheLeaseRegistry ---

    @Test
    fun concurrentLeasesAndIdempotentReleaseOnce() {
        val cleaned = ArrayList<String>()
        val registry = CacheLeaseRegistry(
            isFullyCachedProvider = { false },
            onCleanupKey = { cleaned.add(it) },
        )

        val audioLease = registry.acquireLease("shared_key", PlayerCachePolicy.AUDIO)
        val videoLease = registry.acquireLease("shared_key", PlayerCachePolicy.VIDEO)

        assertEquals(2, registry.activeLeaseCount("shared_key"))
        assertTrue(registry.snapshotActiveLeaseKeys().contains("shared_key"))

        // 多次调用同一租约的 releaseOnce() 不得扣减另一条活跃租约
        audioLease.releaseOnce()
        audioLease.releaseOnce()
        audioLease.releaseOnce()

        assertTrue(audioLease.isReleased)
        assertFalse(videoLease.isReleased)
        assertEquals(1, registry.activeLeaseCount("shared_key"))
        assertTrue(registry.snapshotActiveLeaseKeys().contains("shared_key"))
        assertTrue(cleaned.isEmpty())

        videoLease.releaseOnce()
        assertEquals(0, registry.activeLeaseCount("shared_key"))
        assertFalse(registry.snapshotActiveLeaseKeys().contains("shared_key"))
    }

    @Test
    fun partialCacheWithoutStrongETagClearedOnlyAfterLastLeaseReleases() {
        val cleaned = ArrayList<String>()
        var fullyCached = false
        val registry = CacheLeaseRegistry(
            isFullyCachedProvider = { fullyCached },
            onCleanupKey = { cleaned.add(it) },
        )

        val lease1 = registry.acquireLease("weak_key", PlayerCachePolicy.VIDEO)
        val lease2 = registry.acquireLease("weak_key", PlayerCachePolicy.VIDEO)

        val result = registry.recordUpstreamObservation(
            cacheKey = "weak_key",
            leaseGeneration = lease1.generation,
            policy = PlayerCachePolicy.VIDEO,
            observation = UpstreamHttpObservation(
                statusCode = 200,
                totalLength = 1024L,
                etag = "W/\"weak-1\"",
                hasStrongETag = false,
                acceptRanges = true,
                isNonRange200 = false,
            ),
            persistedMeta = null,
            hasEvictableBudget = { true },
        )
        assertFalse(result.persistStrongETag)

        lease1.releaseOnce()
        assertTrue("仍有活跃租约时不得清理部分缓存", cleaned.isEmpty())

        fullyCached = false
        lease2.releaseOnce()
        assertEquals(listOf("weak_key"), cleaned)

        // 若已完整缓存，则即使无强 ETag 也不得清理
        cleaned.clear()
        val lease3 = registry.acquireLease("complete_key", PlayerCachePolicy.VIDEO)
        registry.recordUpstreamObservation(
            cacheKey = "complete_key",
            leaseGeneration = lease3.generation,
            policy = PlayerCachePolicy.VIDEO,
            observation = UpstreamHttpObservation(
                statusCode = 200,
                totalLength = 1024L,
                etag = null,
                hasStrongETag = false,
                acceptRanges = true,
                isNonRange200 = false,
            ),
            persistedMeta = null,
            hasEvictableBudget = { true },
        )
        fullyCached = true
        lease3.releaseOnce()
        assertTrue(cleaned.isEmpty())
    }

    @Test
    fun etagMismatchIncrementsGenerationAndBlocksStaleLeaseWrites() {
        val registry = CacheLeaseRegistry()
        val lease1 = registry.acquireLease("etag_key", PlayerCachePolicy.VIDEO)
        assertEquals(1L, lease1.generation)

        val firstObs = registry.recordUpstreamObservation(
            cacheKey = "etag_key",
            leaseGeneration = lease1.generation,
            policy = PlayerCachePolicy.VIDEO,
            observation = UpstreamHttpObservation(
                statusCode = 206,
                totalLength = 2048L,
                etag = "\"v1\"",
                hasStrongETag = true,
                acceptRanges = true,
                isNonRange200 = false,
            ),
            persistedMeta = null,
            hasEvictableBudget = { true },
        )
        assertFalse(firstObs.observationResult.versionChanged)
        assertTrue(firstObs.persistStrongETag)
        assertTrue(registry.shouldWriteToDisk("etag_key", 1L))

        // 上游版本变更为 "v2"
        val changedObs = registry.recordUpstreamObservation(
            cacheKey = "etag_key",
            leaseGeneration = lease1.generation,
            policy = PlayerCachePolicy.VIDEO,
            observation = UpstreamHttpObservation(
                statusCode = 206,
                totalLength = 2048L,
                etag = "\"v2\"",
                hasStrongETag = true,
                acceptRanges = true,
                isNonRange200 = false,
            ),
            persistedMeta = null,
            hasEvictableBudget = { true },
        )
        assertTrue(changedObs.observationResult.versionChanged)
        assertEquals(2L, changedObs.observationResult.newGeneration)
        // 旧世代租约立即被禁止写入磁盘
        assertFalse(registry.shouldWriteToDisk("etag_key", lease1.generation))

        // 陈旧世代迟到观测也不得覆盖新世代
        val staleObs = registry.recordUpstreamObservation(
            cacheKey = "etag_key",
            leaseGeneration = 1L,
            policy = PlayerCachePolicy.VIDEO,
            observation = UpstreamHttpObservation(
                statusCode = 200,
                totalLength = 100L,
                etag = "\"v1\"",
                hasStrongETag = true,
                acceptRanges = true,
                isNonRange200 = false,
            ),
            persistedMeta = null,
            hasEvictableBudget = { true },
        )
        assertFalse(staleObs.observationResult.versionChanged)
        assertNull(registry.getAdmission("etag_key", 2L))
    }

    @Test
    fun coldStartPartialWithoutStrongETagIsFlaggedForCleanup() {
        val registry = CacheLeaseRegistry()
        val lease = registry.acquireLease("cold_key", PlayerCachePolicy.AUDIO)
        assertTrue(
            registry.shouldClearColdUnverifiedPartial(
                cacheKey = "cold_key",
                generation = lease.generation,
                hasAnySpans = true,
                isFullyCached = false,
                persistedMeta = PersistedCacheMeta(
                    etag = null,
                    hasStrongETag = false,
                    contentLength = 4096L,
                ),
            ),
        )
        assertFalse(
            registry.shouldClearColdUnverifiedPartial(
                cacheKey = "cold_key",
                generation = lease.generation,
                hasAnySpans = true,
                isFullyCached = false,
                persistedMeta = PersistedCacheMeta(
                    etag = "\"strong\"",
                    hasStrongETag = true,
                    contentLength = 4096L,
                ),
            ),
        )
    }

    // --- 3. LeaseAwareCacheEvictor ---

    @Test
    fun evictorSkipsActiveLeaseKeysAndEvictsOldestUnleasedSpans() {
        val pinned = HashSet<String>()
        val evictor = LeaseAwareCacheEvictor(
            maxBytes = 100L,
            activeLeaseKeysProvider = { pinned.toSet() },
        )
        val fakeCache = FakeCache(evictor)

        // 添加 3 个 span：k1 (t=1, 40B, 已锁定), k2 (t=2, 40B), k3 (t=3, 40B)
        pinned.add("k1")
        fakeCache.addCachedSpan("k1", 0L, 40L, 1L)
        fakeCache.addCachedSpan("k2", 0L, 40L, 2L)
        // 总 80B <= 100B，不淘汰
        assertEquals(80L, evictor.trackedBytes)

        // 再加 k3 (40B) -> 总 120B > 100B；k1 更早但被租约锁定，必须淘汰 k2
        fakeCache.addCachedSpan("k3", 0L, 40L, 3L)
        assertTrue(fakeCache.hasSpan("k1"))
        assertFalse(fakeCache.hasSpan("k2"))
        assertTrue(fakeCache.hasSpan("k3"))
        assertEquals(80L, evictor.trackedBytes)

        // 若全部 span 都被锁定，继续写入也不会死循环，且停止淘汰
        pinned.add("k3")
        pinned.add("k4")
        fakeCache.addCachedSpan("k4", 0L, 40L, 4L)
        assertTrue(fakeCache.hasSpan("k1"))
        assertTrue(fakeCache.hasSpan("k3"))
        assertTrue(fakeCache.hasSpan("k4"))
        assertEquals(120L, evictor.trackedBytes)
        assertFalse(evictor.hasEvictableBudget("k5", 10L))

        // 释放 k1 后预算恢复
        pinned.remove("k1")
        assertTrue(evictor.hasEvictableBudget("k5", 20L))
    }

    // --- 4. RFC 9110 206 / 416 / ETag Parser ---

    @Test
    fun rfc9110ContentRange206And416Validation() {
        val valid = Rfc9110ContentRange.parse206("bytes 100-199/1000", expectedStart = 100L)
        assertNotNull(valid)
        assertEquals(100L, valid!!.start)
        assertEquals(199L, valid.end)
        assertEquals(1000L, valid.totalLength)
        assertEquals(100L, valid.rangeLength)

        val unknownTotal = Rfc9110ContentRange.parse206("bytes 0-511/*", expectedStart = 0L)
        assertNotNull(unknownTotal)
        assertNull(unknownTotal!!.totalLength)
        assertEquals(512L, unknownTotal.rangeLength)

        // 各种畸形或越界 206 必须拒绝
        assertNull(Rfc9110ContentRange.parse206(null, 0L))
        assertNull(Rfc9110ContentRange.parse206("bytes 50-99/1000", expectedStart = 0L)) // start != expectedStart
        assertNull(Rfc9110ContentRange.parse206("bytes 200-100/1000", expectedStart = 200L)) // end < start
        assertNull(Rfc9110ContentRange.parse206("bytes 0-1000/1000", expectedStart = 0L)) // end >= total
        assertNull(Rfc9110ContentRange.parse206("bytes 0-0/0", expectedStart = 0L)) // total == 0
        assertNull(
            Rfc9110ContentRange.parse206("bytes 0-${Long.MAX_VALUE}/*", expectedStart = 0L),
        ) // Long overflow on end - start + 1
        assertNull(Rfc9110ContentRange.parse206("items 0-9/10", expectedStart = 0L))

        val r416Known = Rfc9110ContentRange.parse416("bytes */4096")
        assertEquals(4096L, r416Known?.totalLength)

        val r416Star = Rfc9110ContentRange.parse416("bytes */*")
        assertNotNull(r416Star)
        assertNull(r416Star?.totalLength)

        assertNull(Rfc9110ContentRange.parse416("bytes 0-10/20"))

        assertTrue(Rfc9110Http.isStrongETag("\"abc-123\""))
        assertFalse(Rfc9110Http.isStrongETag("W/\"abc-123\""))
        assertFalse(Rfc9110Http.isStrongETag("w/\"abc-123\""))
        assertFalse(Rfc9110Http.isStrongETag("unquoted"))
        assertFalse(Rfc9110Http.isStrongETag(" "))
    }

    // --- 5. RedirectSafePlayerHttpDataSource & RedirectSecurityPolicy ---

    @Test
    fun http206CapsBytesAndRejectsMalformed206() {
        val payload = "0123456789ABCDEF".toByteArray()
        // 服务端返回 bytes 2-5/16（应严格限制只读取 4 字节），即使流中多给字节也不越界读取
        val source = RedirectSafePlayerHttpDataSource(
            initialHeaders = emptyMap(),
            connectionFactory = { url ->
                FakeHttpURLConnection(
                    url = url,
                    code = 206,
                    headers = mapOf(
                        "Content-Range" to listOf("bytes 2-5/16"),
                        "ETag" to listOf("\"e1\""),
                    ),
                    body = payload.copyOfRange(2, 16),
                )
            },
        )
        val openedLen = source.open(
            DataSpec.Builder()
                .setUri(fakeUri("https://cdn.nga.cn/video.mp4?token=secret"))
                .setPosition(2L)
                .setLength(4L)
                .build(),
        )
        assertEquals(4L, openedLen)
        val readBuf = ByteArray(16)
        val read = source.read(readBuf, 0, readBuf.size)
        assertEquals(4, read)
        assertEquals("2345", String(readBuf, 0, read))
        assertEquals(C.RESULT_END_OF_INPUT, source.read(readBuf, 0, readBuf.size))
        assertEquals("https://cdn.nga.cn/video.mp4", source.lastSanitizedUrl)
        source.close()

        // 畸形 206（start 与请求 position 不一致）必须抛错
        val badSource = RedirectSafePlayerHttpDataSource(
            initialHeaders = emptyMap(),
            connectionFactory = { url ->
                FakeHttpURLConnection(
                    url = url,
                    code = 206,
                    headers = mapOf("Content-Range" to listOf("bytes 0-5/16")),
                    body = ByteArray(6),
                )
            },
        )
        try {
            badSource.open(
                DataSpec.Builder()
                    .setUri(fakeUri("https://cdn.nga.cn/video.mp4"))
                    .setPosition(2L)
                    .build(),
            )
            fail("畸形 206 应当抛出 HttpDataSourceException")
        } catch (e: HttpDataSource.HttpDataSourceException) {
            assertEquals(PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS, e.reason)
        }
    }

    @Test
    fun http416HandlesExactEofAndRejectsWildcardAsGlobalEof() {
        val exactSource = RedirectSafePlayerHttpDataSource(
            initialHeaders = emptyMap(),
            connectionFactory = { url ->
                FakeHttpURLConnection(
                    url = url,
                    code = 416,
                    headers = mapOf("Content-Range" to listOf("bytes */100")),
                )
            },
        )
        val len = exactSource.open(
            DataSpec.Builder()
                .setUri(fakeUri("https://cdn.nga.cn/a.mp4"))
                .setPosition(100L)
                .build(),
        )
        assertEquals(0L, len)
        assertEquals(C.RESULT_END_OF_INPUT, exactSource.read(ByteArray(8), 0, 8))
        exactSource.close()

        // bytes */* 绝不可当作全局 EOF 返回 0，应报越界错误
        val wildcardSource = RedirectSafePlayerHttpDataSource(
            initialHeaders = emptyMap(),
            connectionFactory = { url ->
                FakeHttpURLConnection(
                    url = url,
                    code = 416,
                    headers = mapOf("Content-Range" to listOf("bytes */*")),
                )
            },
        )
        try {
            wildcardSource.open(
                DataSpec.Builder()
                    .setUri(fakeUri("https://cdn.nga.cn/a.mp4"))
                    .setPosition(100L)
                    .build(),
            )
            fail("bytes */* 不得返回 0 EOF")
        } catch (e: DataSourceException) {
            assertEquals(PlaybackException.ERROR_CODE_IO_READ_POSITION_OUT_OF_RANGE, e.reason)
        }
    }

    @Test
    fun nonZeroRangeReceiving200SkipsPrefixAndMarksNonRangeStream() {
        var observed: UpstreamHttpObservation? = null
        val fullBody = "0123456789".toByteArray()
        val source = RedirectSafePlayerHttpDataSource(
            initialHeaders = emptyMap(),
            onResponseObserved = { obs ->
                observed = obs
                ObservationResult(versionChanged = false, newGeneration = 1L)
            },
            connectionFactory = { url ->
                FakeHttpURLConnection(
                    url = url,
                    code = 200,
                    headers = mapOf("Content-Length" to listOf("10")),
                    body = fullBody,
                )
            },
        )
        val remaining = source.open(
            DataSpec.Builder()
                .setUri(fakeUri("https://cdn.nga.cn/a.mp3"))
                .setPosition(4L)
                .build(),
        )
        assertEquals(6L, remaining)
        val capturedObs = observed
        assertNotNull(capturedObs)
        assertTrue(capturedObs!!.isNonRange200)
        assertFalse(capturedObs.acceptRanges)

        val buf = ByteArray(10)
        val n = source.read(buf, 0, buf.size)
        assertEquals(6, n)
        assertEquals("456789", String(buf, 0, n))
        source.close()
    }

    @Test
    fun reusedHttpDataSourceResetsBytesReadAcrossSequentialOpens() {
        val fullPayload = ByteArray(200) { idx -> (idx % 127).toByte() }
        var openIndex = 0
        val source = RedirectSafePlayerHttpDataSource(
            initialHeaders = emptyMap(),
            connectionFactory = { url ->
                openIndex++
                if (openIndex == 1) {
                    FakeHttpURLConnection(
                        url = url,
                        code = 200,
                        headers = mapOf(
                            "Content-Length" to listOf(fullPayload.size.toString()),
                            "Accept-Ranges" to listOf("bytes"),
                        ),
                        body = fullPayload,
                    )
                } else {
                    val slice = fullPayload.copyOfRange(120, 200)
                    FakeHttpURLConnection(
                        url = url,
                        code = 206,
                        headers = mapOf(
                            "Content-Length" to listOf(slice.size.toString()),
                            "Content-Range" to listOf("bytes 120-199/${fullPayload.size}"),
                            "Accept-Ranges" to listOf("bytes"),
                        ),
                        body = slice,
                    )
                }
            },
        )

        // 模拟 Non-Faststart MP4：第一次 open(0) 仅读头部 48 字节后关闭
        assertEquals(
            200L,
            source.open(
                DataSpec.Builder()
                    .setUri(fakeUri("https://cdn.nga.cn/non_faststart.mp4"))
                    .setPosition(0L)
                    .build(),
            ),
        )
        val head = ByteArray(48)
        assertEquals(48, source.read(head, 0, head.size))
        source.close()

        // 复用同一 DataSource 实例跳转尾部读 80 字节 moov，不能因残留 bytesRead=48 提前 EOF
        assertEquals(
            80L,
            source.open(
                DataSpec.Builder()
                    .setUri(fakeUri("https://cdn.nga.cn/non_faststart.mp4"))
                    .setPosition(120L)
                    .setLength(80L)
                    .build(),
            ),
        )
        val tail = ByteArray(80)
        var offset = 0
        while (offset < tail.size) {
            val read = source.read(tail, offset, tail.size - offset)
            if (read == C.RESULT_END_OF_INPUT) break
            offset += read
        }
        assertEquals(80, offset)
        assertArrayEquals(fullPayload.copyOfRange(120, 200), tail)
        assertEquals(C.RESULT_END_OF_INPUT, source.read(ByteArray(4), 0, 4))
        source.close()
    }

    @Test
    fun redirectDowngradeAndPortSchemeSecurityPolicy() {
        val httpsBase = RedirectSecurityPolicy.parseEndpoint("https://custom.example.com:8443/a.mp4")
        val sameExact = RedirectSecurityPolicy.parseEndpoint("https://custom.example.com:8443/b.mp4")
        val diffPort = RedirectSecurityPolicy.parseEndpoint("https://custom.example.com:9443/b.mp4")
        val downgraded = RedirectSecurityPolicy.parseEndpoint("http://custom.example.com:8443/b.mp4")

        assertTrue(
            RedirectSecurityPolicy.shouldKeepSensitiveHeaders(
                initial = httpsBase,
                target = sameExact,
                allowedCredentialDomains = emptyList(),
                allowedCredentialExactHosts = listOf("https://custom.example.com:8443"),
            ),
        )
        assertFalse(
            RedirectSecurityPolicy.shouldKeepSensitiveHeaders(
                initial = httpsBase,
                target = diffPort,
                allowedCredentialDomains = emptyList(),
                allowedCredentialExactHosts = listOf("custom.example.com"),
            ),
        )
        assertFalse(
            RedirectSecurityPolicy.shouldKeepSensitiveHeaders(
                initial = httpsBase,
                target = downgraded,
                allowedCredentialDomains = listOf("example.com"),
                allowedCredentialExactHosts = listOf("custom.example.com:8443"),
            ),
        )

        // 443 默认端口归一化校验
        val httpsDefault = RedirectSecurityPolicy.parseEndpoint("https://bbs.nga.cn/a")
        val httpsExplicit443 = RedirectSecurityPolicy.parseEndpoint("https://img.nga.cn:443/b?sign=1")
        assertTrue(
            RedirectSecurityPolicy.shouldKeepSensitiveHeaders(
                initial = httpsDefault,
                target = httpsExplicit443,
                allowedCredentialDomains = listOf("nga.cn"),
            ),
        )

        // 携带凭据时 HTTPS -> HTTP 重定向直接被拒绝
        val capturedConnections = ArrayList<FakeHttpURLConnection>()
        val sourceWithCreds = RedirectSafePlayerHttpDataSource(
            initialHeaders = mapOf(
                "Cookie" to "nga=secret",
                "Referer" to "https://bbs.nga.cn/",
            ),
            allowedCredentialDomains = listOf("nga.cn"),
            connectionFactory = { url ->
                val c = if (url.protocol == "https") {
                    FakeHttpURLConnection(
                        url = url,
                        code = 302,
                        headers = mapOf("Location" to listOf("http://cdn.nga.cn/video.mp4?token=leak")),
                    )
                } else {
                    FakeHttpURLConnection(url = url, code = 200, body = ByteArray(4))
                }
                capturedConnections.add(c)
                c
            },
        )
        try {
            sourceWithCreds.open(
                DataSpec.Builder()
                    .setUri(fakeUri("https://bbs.nga.cn/attach.mp4"))
                    .build(),
            )
            fail("携带凭据时 HTTPS -> HTTP 降级应当被拦截")
        } catch (e: HttpDataSource.HttpDataSourceException) {
            assertEquals(PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED, e.reason)
        }

        // 无凭据跨域重定向剥离 Referer 并脱敏 lastSanitizedUrl
        val anonConnections = ArrayList<FakeHttpURLConnection>()
        val anonSource = RedirectSafePlayerHttpDataSource(
            initialHeaders = mapOf("Referer" to "https://bbs.nga.cn/"),
            connectionFactory = { url ->
                val c = if (url.host == "bbs.nga.cn") {
                    FakeHttpURLConnection(
                        url = url,
                        code = 302,
                        headers = mapOf("Location" to listOf("https://other.cdn.net/v.mp4?sig=abc#t=10")),
                    )
                } else {
                    FakeHttpURLConnection(
                        url = url,
                        code = 200,
                        headers = mapOf("Content-Length" to listOf("4")),
                        body = "DATA".toByteArray(),
                    )
                }
                anonConnections.add(c)
                c
            },
        )
        assertEquals(
            4L,
            anonSource.open(
                DataSpec.Builder()
                    .setUri(fakeUri("https://bbs.nga.cn/v.mp4?token=1"))
                    .build(),
            ),
        )
        assertFalse(anonConnections.last().sentRequestHeaders.containsKey("Referer"))
        assertEquals("https://other.cdn.net/v.mp4", anonSource.lastSanitizedUrl)
        anonSource.close()
    }

    // --- 6. AdmissionPlayerDataSource (100 MiB / L1=0 / Unknown Length / Disk Full) ---

    @Test
    fun videoPolicyBypassesL1AndEnforces100MiBAndUnknownLengthAndFullDiskRules() {
        val coordinator = InMemoryTestCoordinator(maxDiskBytes = 200L * 1024L * 1024L)
        coordinator.memoryStore["video_key"] = "SHOULD_NEVER_READ".toByteArray()

        // 场景 A: 已知 100 MiB -> 准入磁盘（走 cacheDataSource），且绝对不读/不写 L1 内存
        val cacheDsA = CountingDataSource(returnedLength = 100L * 1024L * 1024L) {
            coordinator.simulateObservation(
                key = "video_100m",
                policy = PlayerCachePolicy.VIDEO,
                observation = UpstreamHttpObservation(
                    statusCode = 200,
                    totalLength = 100L * 1024L * 1024L,
                    etag = "\"v100\"",
                    hasStrongETag = true,
                    acceptRanges = true,
                    isNonRange200 = false,
                ),
            )
        }
        val directDsA = CountingDataSource(returnedLength = 100L * 1024L * 1024L)
        val dsA = AdmissionPlayerDataSource(
            policy = PlayerCachePolicy.VIDEO,
            coordinator = coordinator,
            cacheDataSource = cacheDsA,
            directDataSource = directDsA,
        )
        dsA.open(DataSpec.Builder().setUri(fakeUri("https://cdn.nga.cn/100m.mp4")).setKey("video_100m").build())
        dsA.close()
        assertEquals(1, cacheDsA.openCount)
        assertEquals(0, directDsA.openCount)
        assertEquals(0, coordinator.warmMemoryCalls)

        // 验证即使 L1 里存在同 key 数据，VIDEO 策略也不得命中 L1
        val dsVideoSameKey = AdmissionPlayerDataSource(
            policy = PlayerCachePolicy.VIDEO,
            coordinator = coordinator,
            cacheDataSource = CountingDataSource(returnedLength = 16L) {
                coordinator.simulateObservation(
                    key = "video_key",
                    policy = PlayerCachePolicy.VIDEO,
                    observation = UpstreamHttpObservation(200, 16L, "\"e\"", true, true, false),
                )
            },
            directDataSource = CountingDataSource(returnedLength = 16L),
        )
        assertEquals(
            16L,
            dsVideoSameKey.open(
                DataSpec.Builder().setUri(fakeUri("https://cdn.nga.cn/v.ogg")).setKey("video_key").build(),
            ),
        )
        dsVideoSameKey.close()
        assertEquals(0, coordinator.getMemoryHitCount)

        // 场景 B: 100 MiB + 1 -> 拒绝入盘，后续 seek 复用准入结论直接走 directDataSource
        val cacheDsB = CountingDataSource(returnedLength = 100L * 1024L * 1024L + 1L) {
            coordinator.simulateObservation(
                key = "video_over",
                policy = PlayerCachePolicy.VIDEO,
                observation = UpstreamHttpObservation(
                    statusCode = 200,
                    totalLength = 100L * 1024L * 1024L + 1L,
                    etag = "\"over\"",
                    hasStrongETag = true,
                    acceptRanges = true,
                    isNonRange200 = false,
                ),
            )
        }
        val directDsB = CountingDataSource(returnedLength = 100L * 1024L * 1024L + 1L)
        val dsB = AdmissionPlayerDataSource(
            policy = PlayerCachePolicy.VIDEO,
            coordinator = coordinator,
            cacheDataSource = cacheDsB,
            directDataSource = directDsB,
        )
        dsB.open(DataSpec.Builder().setUri(fakeUri("https://cdn.nga.cn/over.mp4")).setKey("video_over").build())
        dsB.close()
        assertEquals(1, cacheDsB.openCount)
        assertFalse(coordinator.shouldWriteToDisk("video_over", 1L))
        // 第二次 Seek 打开不再经过 cacheDataSource，直接走 directDataSource
        dsB.open(DataSpec.Builder().setUri(fakeUri("https://cdn.nga.cn/over.mp4")).setKey("video_over").setPosition(1024L).build())
        dsB.close()
        assertEquals(1, cacheDsB.openCount)
        assertEquals(1, directDsB.openCount)

        // 场景 C: 未知总长 -> 保守直连不落盘
        val cacheDsC = CountingDataSource(returnedLength = C.LENGTH_UNSET.toLong()) {
            coordinator.simulateObservation(
                key = "video_unknown",
                policy = PlayerCachePolicy.VIDEO,
                observation = UpstreamHttpObservation(
                    statusCode = 200,
                    totalLength = null,
                    etag = null,
                    hasStrongETag = false,
                    acceptRanges = true,
                    isNonRange200 = false,
                ),
            )
        }
        val directDsC = CountingDataSource(returnedLength = C.LENGTH_UNSET.toLong())
        val dsC = AdmissionPlayerDataSource(
            policy = PlayerCachePolicy.VIDEO,
            coordinator = coordinator,
            cacheDataSource = cacheDsC,
            directDataSource = directDsC,
        )
        dsC.open(DataSpec.Builder().setUri(fakeUri("https://cdn.nga.cn/live.mp4")).setKey("video_unknown").build())
        dsC.close()
        assertFalse(coordinator.shouldWriteToDisk("video_unknown", 1L))
        dsC.open(DataSpec.Builder().setUri(fakeUri("https://cdn.nga.cn/live.mp4")).setKey("video_unknown").setPosition(512L).build())
        dsC.close()
        assertEquals(1, directDsC.openCount)

        // 场景 D: 磁盘被活跃租约占满 -> 跳过 CacheDataSink 直连
        coordinator.evictableBudgetOverride = false
        val cacheDsD = CountingDataSource(returnedLength = 1024L) {
            coordinator.simulateObservation(
                key = "video_full_disk",
                policy = PlayerCachePolicy.VIDEO,
                observation = UpstreamHttpObservation(200, 1024L, "\"d\"", true, true, false),
            )
        }
        val directDsD = CountingDataSource(returnedLength = 1024L)
        val dsD = AdmissionPlayerDataSource(
            policy = PlayerCachePolicy.VIDEO,
            coordinator = coordinator,
            cacheDataSource = cacheDsD,
            directDataSource = directDsD,
        )
        dsD.open(DataSpec.Builder().setUri(fakeUri("https://cdn.nga.cn/d.mp4")).setKey("video_full_disk").build())
        dsD.close()
        assertFalse(coordinator.shouldWriteToDisk("video_full_disk", 1L))
        dsD.open(DataSpec.Builder().setUri(fakeUri("https://cdn.nga.cn/d.mp4")).setKey("video_full_disk").setPosition(100L).build())
        dsD.close()
        assertEquals(1, directDsD.openCount)
    }

    @Test
    fun audioPolicyUsesL1MemoryAndWarmsOnClose() {
        val coordinator = InMemoryTestCoordinator(maxDiskBytes = 200L * 1024L * 1024L)
        val bytes = "HELLO_AUDIO".toByteArray()
        coordinator.memoryStore["audio_hit"] = bytes

        val cacheDs = CountingDataSource(returnedLength = bytes.size.toLong())
        val directDs = CountingDataSource(returnedLength = bytes.size.toLong())
        val ds = AdmissionPlayerDataSource(
            policy = PlayerCachePolicy.AUDIO,
            coordinator = coordinator,
            cacheDataSource = cacheDs,
            directDataSource = directDs,
        )
        val openLen = ds.open(
            DataSpec.Builder()
                .setUri(fakeUri("https://cdn.nga.cn/a.mp3"))
                .setKey("audio_hit")
                .setPosition(6L)
                .build(),
        )
        assertEquals(5L, openLen)
        val buf = ByteArray(5)
        assertEquals(5, ds.read(buf, 0, 5))
        assertEquals("AUDIO", String(buf))
        ds.close()

        assertEquals(0, cacheDs.openCount)
        assertEquals(0, directDs.openCount)
        assertEquals(1, coordinator.getMemoryHitCount)
        assertEquals(1, coordinator.warmMemoryCalls)
    }

    @Test
    fun versionChangeRetriesCleanlyWithNewGeneration() {
        val coordinator = InMemoryTestCoordinator(maxDiskBytes = 200L * 1024L * 1024L)
        var attempts = 0
        val cacheDs = object : BaseDataSource(false) {
            override fun open(dataSpec: DataSpec): Long {
                attempts++
                if (attempts == 1) {
                    throw CacheVersionChangedException(2L)
                }
                return 256L
            }

            override fun read(buffer: ByteArray, offset: Int, length: Int): Int = C.RESULT_END_OF_INPUT
            override fun getUri(): Uri? = null
            override fun close() {}
        }
        val directDs = CountingDataSource(returnedLength = 256L)
        val ds = AdmissionPlayerDataSource(
            policy = PlayerCachePolicy.VIDEO,
            coordinator = coordinator,
            cacheDataSource = cacheDs,
            directDataSource = directDs,
        )
        val len = ds.open(
            DataSpec.Builder()
                .setUri(fakeUri("https://cdn.nga.cn/v.mp4"))
                .setKey("retry_key")
                .build(),
        )
        assertEquals(256L, len)
        assertEquals(2, attempts)
        assertEquals(1, coordinator.clearStaleCalls)
        ds.close()
    }

    // --- 7. AtomicFileExporter ---

    @Test
    fun atomicExportVerifiesLengthAndPreservesExistingTargetOnFailure() {
        val tmpDir = Files.createTempDirectory("fnga_export_test").toFile()
        try {
            val dest = File(tmpDir, "video.mp4")
            dest.writeText("ORIGINAL_GOOD_FILE")

            // 写出字节数与预期不一致时，必须失败且保留原目标文件，同时清理所有 .export.tmp
            val failed = AtomicFileExporter.writeAtomically(dest, expectedLength = 100L) { out ->
                out.write("PARTIAL".toByteArray())
                7L
            }
            assertFalse(failed)
            assertEquals("ORIGINAL_GOOD_FILE", dest.readText())
            assertTrue(tmpDir.listFiles().orEmpty().none { it.name.endsWith(".export.tmp") })

            // 写入抛出异常时，同样保留原文件并清理临时文件
            val threw = AtomicFileExporter.writeAtomically(dest, expectedLength = 10L) { out ->
                out.write("12345".toByteArray())
                throw IllegalStateException("disk error")
            }
            assertFalse(threw)
            assertEquals("ORIGINAL_GOOD_FILE", dest.readText())
            assertTrue(tmpDir.listFiles().orEmpty().none { it.name.endsWith(".export.tmp") })

            // 写入完整且长度一致时，原子替换成功
            val newContent = "COMPLETE_NEW_VIDEO_DATA".toByteArray()
            val ok = AtomicFileExporter.writeAtomically(dest, expectedLength = newContent.size.toLong()) { out ->
                out.write(newContent)
                newContent.size.toLong()
            }
            assertTrue(ok)
            assertArrayEquals(newContent, dest.readBytes())
            assertTrue(tmpDir.listFiles().orEmpty().none { it.name.endsWith(".export.tmp") })
        } finally {
            tmpDir.deleteRecursively()
        }
    }

    @Test
    fun atomicExportPreOFallbackHandlesFreshAndOverwriteSafely() {
        val tmpDir = Files.createTempDirectory("fnga_export_preo_test").toFile()
        try {
            // 1. 新文件首次导出（目标文件尚不存在）
            val freshDest = File(tmpDir, "fresh.mp4")
            val freshBytes = "FRESH_PRE_O_EXPORT_PAYLOAD".toByteArray()
            assertFalse(freshDest.exists())
            val freshOk = AtomicFileExporter.writeAtomically(
                destFile = freshDest,
                expectedLength = freshBytes.size.toLong(),
                replaceFile = AtomicFileExporter::replaceAtomicallyPreO,
            ) { out ->
                out.write(freshBytes)
                freshBytes.size.toLong()
            }
            assertTrue(freshOk)
            assertArrayEquals(freshBytes, freshDest.readBytes())
            assertTrue(tmpDir.listFiles().orEmpty().none { it.name.endsWith(".export.tmp") })

            // 2. 覆盖已存在目标文件
            val overwrittenBytes = "OVERWRITTEN_PRE_O_CONTENT_12345".toByteArray()
            val overwriteOk = AtomicFileExporter.writeAtomically(
                destFile = freshDest,
                expectedLength = overwrittenBytes.size.toLong(),
                replaceFile = AtomicFileExporter::replaceAtomicallyPreO,
            ) { out ->
                out.write(overwrittenBytes)
                overwrittenBytes.size.toLong()
            }
            assertTrue(overwriteOk)
            assertArrayEquals(overwrittenBytes, freshDest.readBytes())
            assertTrue(tmpDir.listFiles().orEmpty().none { it.name.endsWith(".export.tmp") })

            // 3. 长度校验失败时不得覆盖目标文件且必须清理临时文件
            val badLen = AtomicFileExporter.writeAtomically(
                destFile = freshDest,
                expectedLength = 999L,
                replaceFile = AtomicFileExporter::replaceAtomicallyPreO,
            ) { out ->
                out.write("SHORT".toByteArray())
                5L
            }
            assertFalse(badLen)
            assertArrayEquals(overwrittenBytes, freshDest.readBytes())
            assertTrue(tmpDir.listFiles().orEmpty().none { it.name.endsWith(".export.tmp") })
        } finally {
            tmpDir.deleteRecursively()
        }
    }

    // --- 8. P1-1: AdmissionPlayerDataSource closes delegate before releasing lease on open failure ---

    @Test
    fun openFailureClosesActiveDelegateBeforeReleasingLease() {
        val coordinator = InMemoryTestCoordinator(maxDiskBytes = 200L * 1024L * 1024L)
        val events = ArrayList<String>()

        // 场景 A: 通用 IOException，且 delegate.close() 抛二次异常时需挂到 suppressed 且仍释放租约
        val ioFailingCacheDs = object : BaseDataSource(false) {
            override fun open(dataSpec: DataSpec): Long {
                events.add("open_io")
                throw IOException("network boom")
            }

            override fun read(buffer: ByteArray, offset: Int, length: Int): Int = C.RESULT_END_OF_INPUT
            override fun getUri(): Uri? = null
            override fun close() {
                events.add("close_io_leaseCount=${coordinator.registry.activeLeaseCount("io_fail_key")}")
                throw IOException("close secondary failure")
            }
        }
        val dsIo = AdmissionPlayerDataSource(
            policy = PlayerCachePolicy.VIDEO,
            coordinator = coordinator,
            cacheDataSource = ioFailingCacheDs,
            directDataSource = CountingDataSource(100L),
        )
        try {
            dsIo.open(
                DataSpec.Builder()
                    .setUri(fakeUri("https://cdn.nga.cn/fail.mp4"))
                    .setKey("io_fail_key")
                    .build(),
            )
            fail("应当重新抛出 IOException")
        } catch (e: IOException) {
            assertEquals("network boom", e.message)
            assertEquals(1, e.suppressed.size)
            assertEquals("close secondary failure", e.suppressed.first().message)
        }
        assertEquals(listOf("open_io", "close_io_leaseCount=1"), events)
        assertEquals(0, coordinator.registry.activeLeaseCount("io_fail_key"))

        // 场景 B: 连续两次 CacheVersionChangedException（第 2 次中止路径）必须关闭 delegate 并释放租约
        events.clear()
        var versionOpenCalls = 0
        var versionCloseCalls = 0
        val doubleVersionChangeDs = object : BaseDataSource(false) {
            override fun open(dataSpec: DataSpec): Long {
                versionOpenCalls++
                events.add("open_v$versionOpenCalls")
                throw CacheVersionChangedException(versionOpenCalls.toLong() + 1L)
            }

            override fun read(buffer: ByteArray, offset: Int, length: Int): Int = C.RESULT_END_OF_INPUT
            override fun getUri(): Uri? = null
            override fun close() {
                versionCloseCalls++
                events.add("close_v${versionCloseCalls}_lease=${coordinator.registry.activeLeaseCount("ver_fail_key")}")
            }
        }
        val dsVer = AdmissionPlayerDataSource(
            policy = PlayerCachePolicy.VIDEO,
            coordinator = coordinator,
            cacheDataSource = doubleVersionChangeDs,
            directDataSource = CountingDataSource(100L),
        )
        try {
            dsVer.open(
                DataSpec.Builder()
                    .setUri(fakeUri("https://cdn.nga.cn/v.mp4"))
                    .setKey("ver_fail_key")
                    .build(),
            )
            fail("第二次 CacheVersionChangedException 应当抛出")
        } catch (e: CacheVersionChangedException) {
            assertEquals(3L, e.newGeneration)
        }
        assertEquals(2, versionOpenCalls)
        assertEquals(2, versionCloseCalls)
        assertEquals(
            listOf("open_v1", "close_v1_lease=1", "open_v2", "close_v2_lease=1"),
            events,
        )
        assertEquals(0, coordinator.registry.activeLeaseCount("ver_fail_key"))
    }

    // --- 9. P1-2: Concurrent two-writer generation guard & deferred stale cleanup ---

    @Test
    fun concurrentOldGenerationWriterIsBlockedAndTriggersDeferredStaleCleanupOnClose() {
        val cleanedKeys = ArrayList<String>()
        val coordinator = InMemoryTestCoordinator(
            maxDiskBytes = 200L * 1024L * 1024L,
            onCleanup = { cleanedKeys.add(it) },
        )
        val dummyCache = FakeCache(LeaseAwareCacheEvictor(1024L, { emptySet() }))

        val key = "concurrent_gen_key"
        val leaseA = coordinator.acquireLease(key, PlayerCachePolicy.VIDEO)
        assertEquals(1L, leaseA.generation)
        val obs1 = coordinator.simulateObservation(
            key = key,
            policy = PlayerCachePolicy.VIDEO,
            observation = UpstreamHttpObservation(
                statusCode = 206,
                totalLength = 2048L,
                etag = "\"v1\"",
                hasStrongETag = true,
                acceptRanges = true,
                isNonRange200 = false,
            ),
            generation = 1L,
        )
        assertFalse(obs1.versionChanged)

        // Writer A 在 generation=1 上打开并写入第一段有效数据
        val delegateA = RecordingDataSink()
        val sinkA = AdmissionCacheDataSink(
            cache = dummyCache,
            coordinator = coordinator,
            activeContextProvider = { key to 1L },
            delegateFactory = { _, _ -> delegateA },
        )
        val spec = DataSpec.Builder()
            .setUri(fakeUri("https://cdn.nga.cn/v.mp4"))
            .setKey(key)
            .build()
        sinkA.open(spec)
        assertEquals(1, delegateA.openCount)
        assertEquals(1, coordinator.registry.activeWriterCount(key))

        val initialGen1Bytes = "GEN1_BEFORE_BUMP".toByteArray()
        sinkA.write(initialGen1Bytes, 0, initialGen1Bytes.size)
        assertArrayEquals(initialGen1Bytes, delegateA.writtenBytes())

        // Writer B 观测到新 ETag ("v2")，触发 generation 1 -> 2
        val leaseB1 = coordinator.acquireLease(key, PlayerCachePolicy.VIDEO)
        val bumpObs = coordinator.simulateObservation(
            key = key,
            policy = PlayerCachePolicy.VIDEO,
            observation = UpstreamHttpObservation(
                statusCode = 206,
                totalLength = 2048L,
                etag = "\"v2\"",
                hasStrongETag = true,
                acceptRanges = true,
                isNonRange200 = false,
            ),
            generation = leaseB1.generation,
        )
        assertTrue(bumpObs.versionChanged)
        assertEquals(2L, bumpObs.newGeneration)

        // Writer B 尝试清理旧缓存，但因 Writer A 仍在排空，清理必须延迟且不得误清
        coordinator.clearStaleResource(key)
        assertTrue("旧世代写入器未关闭前不得提前执行清理", cleanedKeys.isEmpty())
        assertTrue(coordinator.isStaleClearPending(key))
        leaseB1.releaseOnce()

        // Writer B 重试获取 generation=2 租约并收到新响应，但在 Writer A 关闭前禁止开启新的磁盘写入
        val leaseB2 = coordinator.acquireLease(key, PlayerCachePolicy.VIDEO)
        assertEquals(2L, leaseB2.generation)
        val obs2 = coordinator.simulateObservation(
            key = key,
            policy = PlayerCachePolicy.VIDEO,
            observation = UpstreamHttpObservation(
                statusCode = 206,
                totalLength = 2048L,
                etag = "\"v2\"",
                hasStrongETag = true,
                acceptRanges = true,
                isNonRange200 = false,
            ),
            generation = 2L,
        )
        assertFalse(obs2.versionChanged)

        val delegateBBlocked = RecordingDataSink()
        val sinkBWhileDraining = AdmissionCacheDataSink(
            cache = dummyCache,
            coordinator = coordinator,
            activeContextProvider = { key to 2L },
            delegateFactory = { _, _ -> delegateBBlocked },
        )
        sinkBWhileDraining.open(spec)
        sinkBWhileDraining.write("SHOULD_NOT_WRITE_YET".toByteArray(), 0, 20)
        sinkBWhileDraining.close()
        assertEquals(0, delegateBBlocked.openCount)
        assertEquals(0, delegateBBlocked.writtenBytes().size)

        // Writer A 继续调用 write() -> 必须立即检测世代过时、中止脱离 delegateA，绝不转发过期字节
        val staleBytes = "STALE_GEN1_DATA_MUST_BE_BLOCKED".toByteArray()
        sinkA.write(staleBytes, 0, staleBytes.size)
        sinkA.write(staleBytes, 0, staleBytes.size)
        assertArrayEquals(initialGen1Bytes, delegateA.writtenBytes())
        assertEquals(1, delegateA.closeCount)
        assertTrue("Writer A close 前旧缓存尚未触发清理", cleanedKeys.isEmpty())

        // Writer A 关闭 -> 注销最后一个旧写入器 -> 触发延迟清理旧缓存
        sinkA.close()
        assertEquals(0, coordinator.registry.activeWriterCount(key))
        assertEquals(listOf(key), cleanedKeys)
        assertFalse(coordinator.isStaleClearPending(key))
        leaseA.releaseOnce()

        // 清理完成后，generation=2 的新写入器可正常注册并写入干净的 gen2 数据
        val delegateB2 = RecordingDataSink()
        val sinkB2 = AdmissionCacheDataSink(
            cache = dummyCache,
            coordinator = coordinator,
            activeContextProvider = { key to 2L },
            delegateFactory = { _, _ -> delegateB2 },
        )
        sinkB2.open(spec)
        val gen2Bytes = "CLEAN_GEN2_PAYLOAD".toByteArray()
        sinkB2.write(gen2Bytes, 0, gen2Bytes.size)
        sinkB2.close()
        assertEquals(1, delegateB2.openCount)
        assertArrayEquals(gen2Bytes, delegateB2.writtenBytes())
        assertEquals(1, delegateB2.closeCount)

        leaseB2.releaseOnce()
    }

    // --- 10. P1-3: Capped 206 continuation, wildcard 206 total, and length cross-check ---

    @Test
    fun unbounded206CappedChunksContinueSeamlesslyAndReportFullTotalLength() {
        val fullPayload = ByteArray(1024) { idx -> ((idx * 31 + 7) and 0xFF).toByte() }
        val connections = ArrayList<FakeHttpURLConnection>()
        val source = RedirectSafePlayerHttpDataSource(
            initialHeaders = mapOf("User-Agent" to "NgaTest"),
            connectionFactory = { url ->
                val chunkIndex = connections.size
                val conn = if (chunkIndex == 0) {
                    // 第一段限长返回 0-511/1024（并在流中刻意附带多余字节验证严格按 rangeLength 截断）
                    FakeHttpURLConnection(
                        url = url,
                        code = 206,
                        headers = mapOf(
                            "Content-Range" to listOf("bytes 0-511/1024"),
                            "Content-Length" to listOf("512"),
                            "ETag" to listOf("\"chunk-v1\""),
                        ),
                        body = fullPayload.copyOfRange(0, 700),
                    )
                } else {
                    // 第二段续传 512-1023/1024
                    FakeHttpURLConnection(
                        url = url,
                        code = 206,
                        headers = mapOf(
                            "Content-Range" to listOf("bytes 512-1023/1024"),
                            "Content-Length" to listOf("512"),
                            "ETag" to listOf("\"chunk-v1\""),
                        ),
                        body = fullPayload.copyOfRange(512, 1024),
                    )
                }
                connections.add(conn)
                conn
            },
        )

        val openedLen = source.open(
            DataSpec.Builder()
                .setUri(fakeUri("https://cdn.nga.cn/chunked.mp4"))
                .setPosition(0L)
                .setLength(C.LENGTH_UNSET.toLong())
                .build(),
        )
        assertEquals(1024L, openedLen)
        assertEquals(1, connections.size)

        val actual = ByteArrayOutputStream()
        val buf = ByteArray(200)
        while (true) {
            val n = source.read(buf, 0, buf.size)
            if (n == C.RESULT_END_OF_INPUT) break
            actual.write(buf, 0, n)
        }
        source.close()

        assertArrayEquals(fullPayload, actual.toByteArray())
        assertEquals(2, connections.size)
        assertTrue("开启下一分片前必须先断开上一分片连接", connections[0].disconnected)
        assertEquals("bytes=512-", connections[1].sentRequestHeaders["Range"])

        // 续传阶段若 ETag 变化，必须拒绝继续拼接损坏数据
        var mismatchCall = 0
        val mismatchSource = RedirectSafePlayerHttpDataSource(
            initialHeaders = emptyMap(),
            connectionFactory = { url ->
                mismatchCall++
                if (mismatchCall == 1) {
                    FakeHttpURLConnection(
                        url = url,
                        code = 206,
                        headers = mapOf(
                            "Content-Range" to listOf("bytes 0-511/1024"),
                            "ETag" to listOf("\"v1\""),
                        ),
                        body = fullPayload.copyOfRange(0, 512),
                    )
                } else {
                    FakeHttpURLConnection(
                        url = url,
                        code = 206,
                        headers = mapOf(
                            "Content-Range" to listOf("bytes 512-1023/1024"),
                            "ETag" to listOf("\"v2\""),
                        ),
                        body = fullPayload.copyOfRange(512, 1024),
                    )
                }
            },
        )
        assertEquals(
            1024L,
            mismatchSource.open(
                DataSpec.Builder()
                    .setUri(fakeUri("https://cdn.nga.cn/chunked_mutated.mp4"))
                    .setPosition(0L)
                    .setLength(C.LENGTH_UNSET.toLong())
                    .build(),
            ),
        )
        val firstChunk = ByteArray(512)
        assertEquals(512, mismatchSource.read(firstChunk, 0, firstChunk.size))
        try {
            mismatchSource.read(ByteArray(64), 0, 64)
            fail("续传分片 ETag 变化应当抛错中止读取")
        } catch (e: HttpDataSource.HttpDataSourceException) {
            assertEquals(PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS, e.reason)
        } finally {
            mismatchSource.close()
        }
    }

    @Test
    fun unbounded206WithWildcardTotalReturnsLengthUnsetAndLengthCrossCheckRejectsMismatch() {
        val body = ByteArray(512) { idx -> (idx % 127).toByte() }
        val source = RedirectSafePlayerHttpDataSource(
            initialHeaders = emptyMap(),
            connectionFactory = { url ->
                FakeHttpURLConnection(
                    url = url,
                    code = 206,
                    headers = mapOf(
                        "Content-Range" to listOf("bytes 0-511/*"),
                        "Content-Length" to listOf("512"),
                    ),
                    body = body + ByteArray(100),
                )
            },
        )
        val openedLen = source.open(
            DataSpec.Builder()
                .setUri(fakeUri("https://cdn.nga.cn/wildcard.mp4"))
                .setPosition(0L)
                .setLength(C.LENGTH_UNSET.toLong())
                .build(),
        )
        assertEquals(C.LENGTH_UNSET.toLong(), openedLen)

        val out = ByteArrayOutputStream()
        val buf = ByteArray(256)
        while (true) {
            val n = source.read(buf, 0, buf.size)
            if (n == C.RESULT_END_OF_INPUT) break
            out.write(buf, 0, n)
        }
        assertArrayEquals(body, out.toByteArray())
        source.close()

        // ContentMetadata 长度与持久化/内存已知总长不一致时不得判定为完整缓存
        assertNull(
            resolveVerifiedContentLength(
                exoContentLength = 512L,
                persistedContentLength = 1024L,
                knownContentLength = null,
                staleClearPending = false,
            ),
        )
        assertNull(
            resolveVerifiedContentLength(
                exoContentLength = 512L,
                persistedContentLength = null,
                knownContentLength = 1024L,
                staleClearPending = false,
            ),
        )
        assertNull(
            resolveVerifiedContentLength(
                exoContentLength = 1024L,
                persistedContentLength = 1024L,
                knownContentLength = 1024L,
                staleClearPending = true,
            ),
        )
        assertEquals(
            1024L,
            resolveVerifiedContentLength(
                exoContentLength = 1024L,
                persistedContentLength = 1024L,
                knownContentLength = 1024L,
                staleClearPending = false,
            ),
        )
    }

    // --- 11. P1-10: Redirect safe-header allowlist & sticky credential stripping ---

    @Test
    fun untrustedRedirectUsesSafeHeaderAllowlistAndStickyStrippingAcrossBounce() {
        // 场景 A: 重定向到非信任域时，仅保留安全白名单头，剥离任意自定义头（如 X-Custom-Token / X-Api-Key）
        val hopConnections = ArrayList<FakeHttpURLConnection>()
        val source = RedirectSafePlayerHttpDataSource(
            initialHeaders = mapOf(
                "Cookie" to "nga=secret",
                "Authorization" to "Bearer top-secret",
                "X-Custom-Token" to "custom-secret",
                "X-Api-Key" to "api-secret",
                "Referer" to "https://bbs.nga.cn/read.php?tid=1",
                "User-Agent" to "NgaApp/1.0",
                "Accept" to "*/*",
                "Accept-Language" to "zh-CN",
                "Cache-Control" to "no-cache",
                "Pragma" to "no-cache",
                "If-None-Match" to "\"etag-0\"",
            ),
            allowedCredentialDomains = listOf("nga.cn"),
            connectionFactory = { url ->
                val conn = when (url.host) {
                    "bbs.nga.cn" -> FakeHttpURLConnection(
                        url = url,
                        code = 302,
                        headers = mapOf("Location" to listOf("https://untrusted.cdn.net/bounce")),
                    )
                    "untrusted.cdn.net" -> FakeHttpURLConnection(
                        url = url,
                        code = 302,
                        headers = mapOf("Location" to listOf("https://cdn.nga.cn/final.mp4")),
                    )
                    else -> FakeHttpURLConnection(
                        url = url,
                        code = 200,
                        headers = mapOf("Content-Length" to listOf("4")),
                        body = "GOOD".toByteArray(),
                    )
                }
                hopConnections.add(conn)
                conn
            },
        )

        assertEquals(
            4L,
            source.open(
                DataSpec.Builder()
                    .setUri(fakeUri("https://bbs.nga.cn/start.mp4"))
                    .build(),
            ),
        )
        source.close()

        assertEquals(3, hopConnections.size)

        // Hop 0 (trusted origin bbs.nga.cn): 完整请求头均存在
        val hop0 = hopConnections[0].sentRequestHeaders
        assertEquals("nga=secret", hop0["Cookie"])
        assertEquals("Bearer top-secret", hop0["Authorization"])
        assertEquals("custom-secret", hop0["X-Custom-Token"])
        assertEquals("api-secret", hop0["X-Api-Key"])
        assertEquals("NgaApp/1.0", hop0["User-Agent"])

        // Hop 1 (untrusted.cdn.net): 凭据与所有非白名单自定义头必须被剥离，安全白名单头保留
        val hop1 = hopConnections[1].sentRequestHeaders
        assertFalse(hop1.containsKey("Cookie"))
        assertFalse(hop1.containsKey("Authorization"))
        assertFalse(hop1.containsKey("X-Custom-Token"))
        assertFalse(hop1.containsKey("X-Api-Key"))
        assertFalse(hop1.containsKey("Referer"))
        assertEquals("NgaApp/1.0", hop1["User-Agent"])
        assertEquals("*/*", hop1["Accept"])
        assertEquals("zh-CN", hop1["Accept-Language"])
        assertEquals("no-cache", hop1["Cache-Control"])
        assertEquals("no-cache", hop1["Pragma"])
        assertEquals("\"etag-0\"", hop1["If-None-Match"])
        assertEquals("identity", hop1["Accept-Encoding"])

        // Hop 2 (bounce 回 trusted cdn.nga.cn): 剥离状态单调不可逆，绝不得重新附带 Cookie/Authorization/X-Custom-Token
        val hop2 = hopConnections[2].sentRequestHeaders
        assertFalse(hop2.containsKey("Cookie"))
        assertFalse(hop2.containsKey("Authorization"))
        assertFalse(hop2.containsKey("X-Custom-Token"))
        assertFalse(hop2.containsKey("X-Api-Key"))
        assertFalse(hop2.containsKey("Referer"))
        assertEquals("NgaApp/1.0", hop2["User-Agent"])
        assertEquals("*/*", hop2["Accept"])
        assertEquals("identity", hop2["Accept-Encoding"])
    }

    // --- 12. P2-1 & P2-2: Write reservations, post-lease eviction & keyStates pruning ---

    @Test
    fun inFlightReservationsAndPostLeaseEvictionEnforceDiskBudget() {
        lateinit var evictor: LeaseAwareCacheEvictor
        lateinit var fakeCache: FakeCache
        var postLeaseEvictionCalls = 0
        val registry = CacheLeaseRegistry(
            isFullyCachedProvider = { true },
            onLastLeaseReleased = {
                postLeaseEvictionCalls++
                evictor.evictIfOverBudget(fakeCache)
            },
        )
        evictor = LeaseAwareCacheEvictor(
            maxBytes = 100L,
            activeLeaseKeysProvider = registry::snapshotActiveLeaseKeys,
            activeReservedBytesProvider = registry::snapshotReservedBytes,
        )
        fakeCache = FakeCache(evictor)

        // 1. 在途写入预留：kA 刚准入 70B（尚未落盘任何分片），kB 申请 40B 应因 70+40>100 被拒绝
        val leaseA = registry.acquireLease("kA", PlayerCachePolicy.VIDEO)
        registry.recordUpstreamObservation(
            cacheKey = "kA",
            leaseGeneration = leaseA.generation,
            policy = PlayerCachePolicy.VIDEO,
            observation = UpstreamHttpObservation(200, 70L, "\"a\"", true, true, false),
            persistedMeta = null,
            hasEvictableBudget = { incoming -> evictor.hasEvictableBudget("kA", incoming) },
        )
        assertFalse(evictor.hasEvictableBudget("kB", 40L))
        // kA 实际写入 30B 后按 max(actual=30, reserved=70)=70 计算，不重复扣减，kB 申请 30B 可通过
        fakeCache.addCachedSpan("kA", 0L, 30L, 1L)
        assertTrue(evictor.hasEvictableBudget("kB", 30L))
        assertFalse(evictor.hasEvictableBudget("kB", 31L))
        leaseA.releaseOnce()
        // kA 释放租约后预留立即解除
        assertTrue(evictor.hasEvictableBudget("kB", 100L))
        fakeCache.removeResource("kA")

        // 2. 租约全部锁定时缓存暂时超限（120B > 100B），最后一条租约释放时自动触发超限淘汰回落至 <= 100B
        val l1 = registry.acquireLease("p1", PlayerCachePolicy.VIDEO)
        val l2 = registry.acquireLease("p2", PlayerCachePolicy.VIDEO)
        val l3 = registry.acquireLease("p3", PlayerCachePolicy.VIDEO)
        fakeCache.addCachedSpan("p1", 0L, 40L, 10L)
        fakeCache.addCachedSpan("p2", 0L, 40L, 20L)
        fakeCache.addCachedSpan("p3", 0L, 40L, 30L)
        assertEquals(120L, evictor.trackedBytes)
        assertTrue(evictor.isOverBudget())

        val beforeReleaseEvictions = postLeaseEvictionCalls
        l1.releaseOnce()
        assertEquals(beforeReleaseEvictions + 1, postLeaseEvictionCalls)
        assertFalse("释放 p1 租约后应自动淘汰超限的 p1 分片", fakeCache.hasSpan("p1"))
        assertTrue(fakeCache.hasSpan("p2"))
        assertTrue(fakeCache.hasSpan("p3"))
        assertEquals(80L, evictor.trackedBytes)
        assertFalse(evictor.isOverBudget())

        l2.releaseOnce()
        l3.releaseOnce()
    }

    @Test
    fun idleKeyStatesArePrunedAndBoundedOverLongSessions() {
        val registry = CacheLeaseRegistry(
            isFullyCachedProvider = { true },
            maxIdleKeyStates = 3,
        )

        // 无历史元数据的空闲 key 在最后一条租约释放后立即从 keyStates 清理
        val simpleLease = registry.acquireLease("ephemeral_key", PlayerCachePolicy.AUDIO)
        assertEquals(1, registry.trackedKeyStateCount())
        assertTrue(registry.snapshotActiveLeaseKeys().contains("ephemeral_key"))
        simpleLease.releaseOnce()
        assertEquals(0, registry.trackedKeyStateCount())
        assertTrue(registry.snapshotActiveLeaseKeys().isEmpty())

        // 活跃 key 绝不会被空闲淘汰；有准入历史记录的空闲 key 严格受 maxIdleKeyStates 上限约束
        val activeLease = registry.acquireLease("pinned_active", PlayerCachePolicy.VIDEO)
        registry.recordUpstreamObservation(
            cacheKey = "pinned_active",
            leaseGeneration = activeLease.generation,
            policy = PlayerCachePolicy.VIDEO,
            observation = UpstreamHttpObservation(200, 1024L, "\"p\"", true, true, false),
            persistedMeta = null,
            hasEvictableBudget = { true },
        )

        for (i in 1..10) {
            val k = "history_key_$i"
            val l = registry.acquireLease(k, PlayerCachePolicy.VIDEO)
            registry.recordUpstreamObservation(
                cacheKey = k,
                leaseGeneration = l.generation,
                policy = PlayerCachePolicy.VIDEO,
                observation = UpstreamHttpObservation(200, 2048L, "\"e$i\"", true, true, false),
                persistedMeta = null,
                hasEvictableBudget = { true },
            )
            l.releaseOnce()
        }

        // 1 条活跃 + 最多 3 条空闲历史 = 4 条，不会随浏览量无限增长
        assertEquals(4, registry.trackedKeyStateCount())
        assertEquals(setOf("pinned_active"), registry.snapshotActiveLeaseKeys())
        assertNotNull(registry.getAdmission("pinned_active", activeLease.generation))
        // 最早的空闲 key 已被回收，最近 3 个空闲 key 仍保留
        assertNull(registry.getAdmission("history_key_1", 1L))
        assertNotNull(registry.getAdmission("history_key_10", 1L))

        activeLease.releaseOnce()
        // 全部释放后仍受 maxIdleKeyStates=3 约束
        assertEquals(3, registry.trackedKeyStateCount())
    }

    // --- Helpers & Test Fakes ---

    private fun fakeUri(raw: String): Uri {
        val parsed = java.net.URI(raw)
        val uri = Mockito.mock(Uri::class.java)
        Mockito.`when`(uri.toString()).thenReturn(raw)
        Mockito.`when`(uri.scheme).thenReturn(parsed.scheme)
        Mockito.`when`(uri.host).thenReturn(parsed.host)
        Mockito.`when`(uri.port).thenReturn(parsed.port)
        Mockito.`when`(uri.path).thenReturn(parsed.path)
        Mockito.`when`(uri.query).thenReturn(parsed.query)
        Mockito.`when`(uri.fragment).thenReturn(parsed.fragment)
        return uri
    }

    private class FakeHttpURLConnection(
        url: URL,
        private val code: Int,
        private val headers: Map<String, List<String>> = emptyMap(),
        private val body: ByteArray = ByteArray(0),
        private val contentTypeHeader: String? = "video/mp4",
    ) : HttpURLConnection(url) {
        val sentRequestHeaders = LinkedHashMap<String, String>()
        var disconnected = false
            private set

        override fun connect() {}
        override fun disconnect() {
            disconnected = true
        }
        override fun usingProxy(): Boolean = false

        override fun setRequestProperty(key: String?, value: String?) {
            if (key != null && value != null) {
                sentRequestHeaders[key] = value
            }
        }

        override fun getResponseCode(): Int = code
        override fun getResponseMessage(): String = "HTTP $code"
        override fun getContentType(): String? = contentTypeHeader

        override fun getHeaderField(name: String?): String? {
            if (name == null) return null
            return headers.entries.firstOrNull { it.key.equals(name, ignoreCase = true) }
                ?.value?.firstOrNull()
        }

        override fun getHeaderFields(): MutableMap<String, MutableList<String>> {
            val out = LinkedHashMap<String, MutableList<String>>()
            for ((k, v) in headers) {
                out[k] = v.toMutableList()
            }
            return out
        }

        override fun getInputStream(): InputStream = ByteArrayInputStream(body)
    }

    private class FakeCache(
        private val evictor: LeaseAwareCacheEvictor,
    ) : Cache {
        private val spansByKey = HashMap<String, TreeSet<CacheSpan>>()

        fun addCachedSpan(key: String, pos: Long, len: Long, touchTs: Long) {
            evictor.onStartFile(this, key, pos, len)
            val span = CacheSpan(key, pos, len, touchTs, File("dummy"))
            spansByKey.getOrPut(key) { TreeSet() }.add(span)
            evictor.onSpanAdded(this, span)
        }

        fun hasSpan(key: String): Boolean = spansByKey[key]?.isNotEmpty() == true

        override fun getUid(): Long = 1L
        override fun release() {}
        override fun addListener(key: String, listener: Cache.Listener): NavigableSet<CacheSpan> = TreeSet()
        override fun removeListener(key: String, listener: Cache.Listener) {}
        override fun getCachedSpans(key: String): NavigableSet<CacheSpan> = spansByKey[key] ?: TreeSet()
        override fun getKeys(): MutableSet<String> = spansByKey.keys
        override fun getCacheSpace(): Long = evictor.trackedBytes
        override fun startReadWrite(key: String, position: Long, length: Long): CacheSpan =
            throw UnsupportedOperationException()
        override fun startReadWriteNonBlocking(key: String, position: Long, length: Long): CacheSpan? = null
        override fun startFile(key: String, position: Long, length: Long): File = File("dummy")
        override fun commitFile(file: File, length: Long) {}
        override fun releaseHoleSpan(holeSpan: CacheSpan) {}
        override fun removeResource(key: String) {
            val spans = spansByKey.remove(key)?.toList().orEmpty()
            for (s in spans) evictor.onSpanRemoved(this, s)
        }
        override fun removeSpan(span: CacheSpan) {
            spansByKey[span.key]?.remove(span)
            evictor.onSpanRemoved(this, span)
        }
        override fun isCached(key: String, position: Long, length: Long): Boolean = false
        override fun getCachedLength(key: String, position: Long, length: Long): Long = 0L
        override fun getCachedBytes(key: String, position: Long, length: Long): Long = 0L
        override fun applyContentMetadataMutations(key: String, mutations: ContentMetadataMutations) {}
        override fun getContentMetadata(key: String): ContentMetadata =
            error("unused")
    }

    private class CountingDataSource(
        private val returnedLength: Long,
        private val onOpenHook: (() -> Unit)? = null,
    ) : BaseDataSource(false) {
        var openCount = 0
            private set

        override fun open(dataSpec: DataSpec): Long {
            openCount++
            onOpenHook?.invoke()
            return returnedLength
        }

        override fun read(buffer: ByteArray, offset: Int, length: Int): Int = C.RESULT_END_OF_INPUT
        override fun getUri(): Uri? = null
        override fun close() {}
    }

    private class RecordingDataSink : DataSink {
        private val buffer = ByteArrayOutputStream()
        var openCount = 0
            private set
        var closeCount = 0
            private set

        fun writtenBytes(): ByteArray = buffer.toByteArray()

        override fun open(dataSpec: DataSpec) {
            openCount++
        }

        override fun write(buffer: ByteArray, offset: Int, length: Int) {
            this.buffer.write(buffer, offset, length)
        }

        override fun close() {
            closeCount++
        }
    }

    private class InMemoryTestCoordinator(
        private val maxDiskBytes: Long,
        private val onCleanup: (String) -> Unit = {},
    ) : PlayerCacheCoordinator {
        val registry = CacheLeaseRegistry(
            onCleanupKey = { key ->
                onCleanup(key)
            },
        )
        val memoryStore = HashMap<String, ByteArray>()
        var evictableBudgetOverride: Boolean? = null
        var getMemoryHitCount = 0
        var warmMemoryCalls = 0
        var clearStaleCalls = 0

        override fun acquireLease(cacheKey: String, policy: PlayerCachePolicy): CacheLease =
            registry.acquireLease(cacheKey, policy)

        override fun getMemoryBytes(cacheKey: String): ByteArray? {
            val res = memoryStore[cacheKey]
            if (res != null) getMemoryHitCount++
            return res
        }

        override fun warmMemoryIfComplete(cacheKey: String, policy: PlayerCachePolicy) {
            if (!policy.useMemoryCache) return
            warmMemoryCalls++
        }

        override fun isFullyCached(cacheKey: String, policy: PlayerCachePolicy): Boolean =
            !registry.isStaleClearPending(cacheKey) &&
                policy.useMemoryCache &&
                memoryStore.containsKey(cacheKey)

        override fun getAdmission(cacheKey: String, generation: Long): AdmissionDecision? =
            registry.getAdmission(cacheKey, generation)

        override fun shouldWriteToDisk(cacheKey: String, generation: Long): Boolean =
            registry.shouldWriteToDisk(cacheKey, generation)

        override fun tryRegisterCacheWriter(cacheKey: String, generation: Long): Boolean =
            registry.tryRegisterCacheWriter(cacheKey, generation)

        override fun isWriterGenerationCurrent(cacheKey: String, generation: Long): Boolean =
            registry.isWriterGenerationCurrent(cacheKey, generation)

        override fun unregisterCacheWriter(cacheKey: String, generation: Long) {
            if (registry.unregisterCacheWriter(cacheKey, generation) { key -> onCleanup(key) }) {
                clearStaleCalls++
            }
        }

        override fun isStaleClearPending(cacheKey: String): Boolean =
            registry.isStaleClearPending(cacheKey)

        override fun hasEvictableBudget(cacheKey: String, incomingBytes: Long): Boolean =
            evictableBudgetOverride ?: (incomingBytes <= maxDiskBytes)

        override fun clearColdUnverifiedPartialIfNeeded(cacheKey: String, generation: Long) {}
        override fun clearStaleResource(cacheKey: String) {
            registry.consumePendingClearIfSafe(cacheKey) { key ->
                clearStaleCalls++
                onCleanup(key)
            }
        }
        override fun removeEmptyMetadataIfUnspanned(cacheKey: String) {}

        override fun onUpstreamResponse(
            cacheKey: String,
            generation: Long,
            policy: PlayerCachePolicy,
            observation: UpstreamHttpObservation,
        ): ObservationResult = simulateObservation(cacheKey, policy, observation, generation)

        fun simulateObservation(
            key: String,
            policy: PlayerCachePolicy,
            observation: UpstreamHttpObservation,
            generation: Long = registry.currentGeneration(key),
        ): ObservationResult = registry.recordUpstreamObservation(
            cacheKey = key,
            leaseGeneration = generation,
            policy = policy,
            observation = observation,
            persistedMeta = null,
            hasEvictableBudget = { incoming -> hasEvictableBudget(key, incoming) },
        ).observationResult
    }
}
