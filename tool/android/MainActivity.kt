package com.example.object_lock_ai

import android.content.ContentValues
import android.graphics.Bitmap
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.nio.ByteBuffer
import java.util.concurrent.Executors
import kotlin.math.abs

class MainActivity : FlutterActivity() {
    private val channelName = "object_lock_ai/recording_export"
    private val mediaExecutor = Executors.newSingleThreadExecutor()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                if (call.method !in setOf(
                        "muxRecording",
                        "exportAudioToMusic",
                        "createVideoThumbnail"
                    )
                ) {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                // File parsing, muxing, and MediaStore copies can take seconds.
                // Keep all of that work off Flutter's UI thread.
                mediaExecutor.execute {
                    try {
                        val response = when (call.method) {
                            "muxRecording" -> {
                                val videoPath = call.argument<String>("videoPath")
                                    ?: error("videoPath is required")
                                val audioPath = call.argument<String>("audioPath")
                                    ?: error("audioPath is required")
                                val outputPath = call.argument<String>("outputPath")
                                    ?: error("outputPath is required")
                                val offsetMs = call.argument<Number>("audioStartOffsetMs")?.toLong() ?: 0L
                                muxRecording(videoPath, audioPath, outputPath, offsetMs)
                                outputPath
                            }
                            "exportAudioToMusic" -> {
                                val sourcePath = call.argument<String>("sourcePath")
                                    ?: error("sourcePath is required")
                                val displayName = call.argument<String>("displayName")
                                    ?: error("displayName is required")
                                exportAudioToMusic(sourcePath, displayName)
                            }
                            "createVideoThumbnail" -> {
                                val videoPath = call.argument<String>("videoPath")
                                    ?: error("videoPath is required")
                                val outputPath = call.argument<String>("outputPath")
                                    ?: error("outputPath is required")
                                createVideoThumbnail(videoPath, outputPath)
                            }
                            else -> error("Unsupported recording export operation.")
                        }
                        runOnUiThread { result.success(response) }
                    } catch (error: Exception) {
                        runOnUiThread {
                            result.error("RECORDING_EXPORT_FAILED", error.message, null)
                        }
                    }
                }
            }
    }

    private data class MuxTrack(
        val extractor: MediaExtractor,
        val outputTrack: Int,
        val offsetUs: Long,
        val buffer: ByteBuffer,
        val info: MediaCodec.BufferInfo = MediaCodec.BufferInfo(),
        var exhausted: Boolean = false,
        var samplesWritten: Long = 0L
    )

    private fun muxRecording(
        videoPath: String,
        audioPath: String,
        outputPath: String,
        audioStartOffsetMs: Long
    ) {
        require(Build.VERSION.SDK_INT >= Build.VERSION_CODES.JELLY_BEAN_MR2) {
            "MP4 media muxing requires Android 4.3 or later."
        }
        val videoFile = File(videoPath)
        val audioFile = File(audioPath)
        require(videoFile.isFile && videoFile.length() > 0) { "Video source is missing or empty." }
        require(audioFile.isFile && audioFile.length() > 0) { "Audio source is missing or empty." }

        val output = File(outputPath)
        output.parentFile?.mkdirs()
        if (output.exists()) output.delete()

        val videoExtractor = MediaExtractor()
        val audioExtractor = MediaExtractor()
        var muxer: MediaMuxer? = null
        var muxerStarted = false
        try {
            videoExtractor.setDataSource(videoFile.absolutePath)
            audioExtractor.setDataSource(audioFile.absolutePath)

            val videoInputTrack = findTrack(videoExtractor, "video/")
            val audioInputTrack = findTrack(audioExtractor, "audio/")
            val videoFormat = videoExtractor.getTrackFormat(videoInputTrack)
            val audioFormat = audioExtractor.getTrackFormat(audioInputTrack)

            muxer = MediaMuxer(output.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            val videoOutputTrack = muxer.addTrack(videoFormat)
            val audioOutputTrack = muxer.addTrack(audioFormat)
            val metadataRetriever = MediaMetadataRetriever()
            try {
                try {
                    metadataRetriever.setDataSource(videoFile.absolutePath)
                    val rotation = metadataRetriever
                        .extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)
                        ?.toIntOrNull()
                    if (rotation != null) muxer.setOrientationHint(rotation)
                } catch (_: Exception) {
                    // The video extractor remains authoritative; missing optional
                    // rotation metadata must not prevent a valid audio/video mux.
                }
            } finally {
                metadataRetriever.release()
            }
            muxer.start()
            muxerStarted = true

            videoExtractor.selectTrack(videoInputTrack)
            audioExtractor.selectTrack(audioInputTrack)
            val videoBuffer = ByteBuffer.allocate(sampleBufferSize(videoFormat))
            val audioBuffer = ByteBuffer.allocate(sampleBufferSize(audioFormat))
            require(audioStartOffsetMs in -60_000L..60_000L) {
                "Audio/video start offset is outside the supported one-minute range."
            }
            // Keep the measured signed offset. If audio began before video,
            // shift both tracks forward by the same amount so no MP4 PTS is
            // negative and their relative synchronization remains unchanged.
            val audioOffsetUs = audioStartOffsetMs * 1000L
            val timelineShiftUs = if (audioOffsetUs < 0L) -audioOffsetUs else 0L
            val tracks = listOf(
                MuxTrack(videoExtractor, videoOutputTrack, timelineShiftUs, videoBuffer),
                MuxTrack(
                    audioExtractor,
                    audioOutputTrack,
                    audioOffsetUs + timelineShiftUs,
                    audioBuffer
                )
            )

            // Write the next sample from whichever source has the earlier adjusted
            // presentation timestamp. This keeps the MP4 tracks interleaved and
            // preserves the measured microphone start delay.
            // Drain each input independently. Reaching EOS on one extractor must
            // never terminate the other track before its remaining samples are muxed.
            while (tracks.any { !it.exhausted }) {
                var next: MuxTrack? = null
                var nextTime = Long.MAX_VALUE
                for (track in tracks) {
                    if (track.exhausted) continue
                    val sampleTime = track.extractor.sampleTime
                    if (sampleTime < 0L) {
                        track.exhausted = true
                        continue
                    }
                    val adjustedTime = sampleTime + track.offsetUs
                    if (adjustedTime < nextTime) {
                        next = track
                        nextTime = adjustedTime
                    }
                }
                val track = next ?: continue
                track.buffer.clear()
                val size = track.extractor.readSampleData(track.buffer, 0)
                if (size < 0) {
                    track.exhausted = true
                    continue
                }
                track.buffer.position(0)
                track.buffer.limit(size)
                track.info.set(0, size, nextTime, track.extractor.sampleFlags)
                muxer.writeSampleData(track.outputTrack, track.buffer, track.info)
                track.samplesWritten += 1
                if (!track.extractor.advance()) {
                    track.exhausted = true
                }
            }
            require(tracks.all { it.samplesWritten > 0L }) {
                "Muxing produced an empty audio or video track."
            }
            muxer.stop()
            muxerStarted = false
            require(output.isFile && output.length() > 0L) { "Muxed MP4 output is empty." }
            verifyMuxedOutput(output, audioStartOffsetMs)
        } catch (error: Exception) {
            output.delete()
            throw error
        } finally {
            if (muxerStarted) {
                try { muxer?.stop() } catch (_: Exception) { }
            }
            try { muxer?.release() } catch (_: Exception) { }
            videoExtractor.release()
            audioExtractor.release()
        }
    }

    private fun verifyMuxedOutput(output: File, expectedAudioOffsetMs: Long) {
        val extractor = MediaExtractor()
        try {
            extractor.setDataSource(output.absolutePath)
            val videoTrack = findTrack(extractor, "video/")
            val audioTrack = findTrack(extractor, "audio/")
            extractor.selectTrack(videoTrack)
            extractor.selectTrack(audioTrack)
            var videoSamples = 0L
            var audioSamples = 0L
            var videoFirstPresentationTimeUs = -1L
            var audioFirstPresentationTimeUs = -1L
            var videoLastPresentationTimeUs = -1L
            var audioLastPresentationTimeUs = -1L
            while (extractor.sampleTrackIndex >= 0) {
                when (extractor.sampleTrackIndex) {
                    videoTrack -> {
                        videoSamples += 1
                        if (videoFirstPresentationTimeUs < 0L) {
                            videoFirstPresentationTimeUs = extractor.sampleTime
                        }
                        videoLastPresentationTimeUs =
                            maxOf(videoLastPresentationTimeUs, extractor.sampleTime)
                    }
                    audioTrack -> {
                        audioSamples += 1
                        if (audioFirstPresentationTimeUs < 0L) {
                            audioFirstPresentationTimeUs = extractor.sampleTime
                        }
                        audioLastPresentationTimeUs =
                            maxOf(audioLastPresentationTimeUs, extractor.sampleTime)
                    }
                }
                if (!extractor.advance()) break
            }
            require(videoSamples > 0L && audioSamples > 0L) {
                "Muxed MP4 must contain non-empty audio and video tracks."
            }
            val videoFormat = extractor.getTrackFormat(videoTrack)
            val audioFormat = extractor.getTrackFormat(audioTrack)
            val videoDurationUs = if (videoFormat.containsKey(MediaFormat.KEY_DURATION)) {
                maxOf(videoFormat.getLong(MediaFormat.KEY_DURATION), videoLastPresentationTimeUs)
            } else {
                videoLastPresentationTimeUs
            }
            val audioDurationUs = if (audioFormat.containsKey(MediaFormat.KEY_DURATION)) {
                maxOf(audioFormat.getLong(MediaFormat.KEY_DURATION), audioLastPresentationTimeUs)
            } else {
                audioLastPresentationTimeUs
            }
            require(videoDurationUs > 0L && audioDurationUs > 0L) {
                "Muxed MP4 must contain valid audio and video presentation timelines."
            }
            val actualAudioOffsetUs =
                audioFirstPresentationTimeUs - videoFirstPresentationTimeUs
            val expectedAudioOffsetUs = expectedAudioOffsetMs * 1000L
            require(abs(actualAudioOffsetUs - expectedAudioOffsetUs) <= 100_000L) {
                "Muxed audio/video start offset differs from the measured offset by more than 100 ms."
            }
        } finally {
            extractor.release()
        }
    }

    private fun findTrack(extractor: MediaExtractor, prefix: String): Int {
        for (index in 0 until extractor.trackCount) {
            val mime = extractor.getTrackFormat(index).getString(MediaFormat.KEY_MIME) ?: continue
            if (mime.startsWith(prefix)) return index
        }
        error("The recording does not contain a $prefix track.")
    }

    private fun sampleBufferSize(format: MediaFormat): Int {
        val requested = if (format.containsKey(MediaFormat.KEY_MAX_INPUT_SIZE)) {
            format.getInteger(MediaFormat.KEY_MAX_INPUT_SIZE)
        } else {
            1024 * 1024
        }
        return requested.coerceIn(256 * 1024, 8 * 1024 * 1024)
    }

    private fun createVideoThumbnail(videoPath: String, outputPath: String): String {
        val source = File(videoPath)
        require(source.isFile && source.length() > 0L) {
            "Video source is missing or empty."
        }
        val output = File(outputPath)
        output.parentFile?.mkdirs()
        val retriever = MediaMetadataRetriever()
        var frame: Bitmap? = null
        try {
            retriever.setDataSource(source.absolutePath)
            val decoded = retriever.getFrameAtTime(
                0L,
                MediaMetadataRetriever.OPTION_CLOSEST_SYNC
            ) ?: error("The video does not contain a decodable preview frame.")
            frame = decoded
            FileOutputStream(output).use { stream ->
                require(decoded.compress(Bitmap.CompressFormat.JPEG, 72, stream)) {
                    "Android could not encode the video thumbnail."
                }
            }
            require(output.isFile && output.length() > 0L) {
                "Generated video thumbnail is empty."
            }
            return output.absolutePath
        } catch (error: Exception) {
            output.delete()
            throw error
        } finally {
            frame?.recycle()
            retriever.release()
        }
    }

    private fun exportAudioToMusic(sourcePath: String, displayName: String): String {
        require(Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            "Exporting audio to the public Music library requires Android 10 or later."
        }
        val source = File(sourcePath)
        require(source.isFile && source.length() > 0L) { "Audio source is missing or empty." }

        val values = ContentValues().apply {
            put(MediaStore.Audio.Media.DISPLAY_NAME, displayName)
            put(MediaStore.Audio.Media.MIME_TYPE, "audio/mp4")
            put(MediaStore.Audio.Media.RELATIVE_PATH, "${Environment.DIRECTORY_MUSIC}/Object Lock AI")
            put(MediaStore.Audio.Media.IS_PENDING, 1)
        }
        val uri: Uri = contentResolver.insert(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, values)
            ?: error("Android could not create a Music library entry.")
        try {
            contentResolver.openOutputStream(uri, "w")?.use { output ->
                FileInputStream(source).use { input -> input.copyTo(output) }
            } ?: error("Android could not open the Music library output.")
            val published = ContentValues().apply {
                put(MediaStore.Audio.Media.IS_PENDING, 0)
            }
            contentResolver.update(uri, published, null, null)
            return uri.toString()
        } catch (error: Exception) {
            contentResolver.delete(uri, null, null)
            throw error
        }
    }
}
