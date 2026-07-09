package com.example.worship_team_chords

import android.content.Context
import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.os.Build
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.ln
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sqrt

class OfflineChordAnalyzer(private val context: Context) {
    private val targetSampleRate = 11025
    private val maxAnalysisSeconds = 900

    fun analyze(
        audioPath: String,
        songUid: String,
        key: String,
        bpm: Int,
        beatsPerBar: Int
    ): Map<String, Any> {
        val file = File(audioPath)

        if (!file.exists()) {
            throw IllegalArgumentException("Audio file was not found: $audioPath")
        }

        val decoded = decodeToMonoSamples(audioPath)

        if (decoded.samples.size < targetSampleRate) {
            throw IllegalStateException("Audio is too short or could not be decoded.")
        }

        val safeBpm = if (bpm in 40..220) bpm else 72
        val safeBeatsPerBar = if (beatsPerBar in 2..12) beatsPerBar else 4

        val barMs = ((60000.0 / safeBpm) * safeBeatsPerBar)
            .coerceIn(1200.0, 4500.0)

        val windowMs = barMs.coerceIn(1400.0, 3200.0)

        val stepSamples = max(
            2048,
            ((barMs / 1000.0) * decoded.sampleRate).toInt()
        )

        val windowSamples = max(
            4096,
            ((windowMs / 1000.0) * decoded.sampleRate).toInt()
        )

        val candidates = buildDiatonicCandidates(key)

        val markers = ArrayList<Map<String, Any>>()

        var start = 0
        var lastChord = ""
        var index = 0

        while (start + 2048 < decoded.samples.size) {
            val length = min(windowSamples, decoded.samples.size - start)

            val pick = detectChord(
                samples = decoded.samples,
                start = start,
                length = length,
                sampleRate = decoded.sampleRate,
                candidates = candidates
            )

            val timeMs = ((start.toDouble() / decoded.sampleRate) * 1000.0).toInt()

            if (pick.chord.isNotBlank() && pick.chord != lastChord) {
                markers.add(
                    hashMapOf(
                        "id" to "offline_${songUid}_${index}_${timeMs}",
                        "timeMs" to timeMs,
                        "chord" to pick.chord,
                        "note" to "Offline Draft • ${pick.confidence.toInt()}%",
                        "confidence" to pick.confidence,
                        "source" to "offline_lite"
                    )
                )

                lastChord = pick.chord
                index++
            }

            start += stepSamples
        }

        if (markers.isEmpty()) {
            val fallbackChord = noteName(noteIndex(key))

            markers.add(
                hashMapOf(
                    "id" to "offline_${songUid}_fallback_0",
                    "timeMs" to 0,
                    "chord" to fallbackChord,
                    "note" to "Offline Draft • needs verification",
                    "confidence" to 35.0,
                    "source" to "offline_lite"
                )
            )
        }

        return hashMapOf(
            "durationMs" to decoded.durationMs,
            "sampleRate" to decoded.sampleRate,
            "mode" to "offline_lite",
            "keyGuide" to key,
            "bpmGuide" to safeBpm,
            "beatsPerBar" to safeBeatsPerBar,
            "markers" to markers
        )
    }

    private fun decodeToMonoSamples(audioPath: String): DecodedAudio {
        val metadataDurationMs = readDurationMs(audioPath)

        val extractor = MediaExtractor()
        var codec: MediaCodec? = null

        try {
            extractor.setDataSource(audioPath)

            var trackIndex = -1
            var inputFormat: MediaFormat? = null

            for (i in 0 until extractor.trackCount) {
                val format = extractor.getTrackFormat(i)
                val mime = format.getString(MediaFormat.KEY_MIME) ?: ""

                if (mime.startsWith("audio/")) {
                    trackIndex = i
                    inputFormat = format
                    break
                }
            }

            if (trackIndex < 0 || inputFormat == null) {
                throw IllegalStateException("No audio track found in file.")
            }

            extractor.selectTrack(trackIndex)

            val mime = inputFormat.getString(MediaFormat.KEY_MIME)
                ?: throw IllegalStateException("Missing audio MIME type.")

            codec = MediaCodec.createDecoderByType(mime)
            codec.configure(inputFormat, null, null, 0)
            codec.start()

            val outputSamples = FloatList()
            val bufferInfo = MediaCodec.BufferInfo()

            var inputDone = false
            var outputDone = false

            var sourceSampleRate = getIntOrDefault(
                inputFormat,
                MediaFormat.KEY_SAMPLE_RATE,
                44100
            )

            var channelCount = getIntOrDefault(
                inputFormat,
                MediaFormat.KEY_CHANNEL_COUNT,
                2
            )

            var pcmEncoding = AudioFormat.ENCODING_PCM_16BIT
            var sourceFrameIndex = 0L

            val maxOutputSamples = targetSampleRate * maxAnalysisSeconds

            while (!outputDone && outputSamples.size < maxOutputSamples) {
                if (!inputDone) {
                    val inputIndex = codec.dequeueInputBuffer(10000)

                    if (inputIndex >= 0) {
                        val inputBuffer = codec.getInputBuffer(inputIndex)

                        if (inputBuffer != null) {
                            inputBuffer.clear()

                            val sampleSize = extractor.readSampleData(
                                inputBuffer,
                                0
                            )

                            if (sampleSize < 0) {
                                codec.queueInputBuffer(
                                    inputIndex,
                                    0,
                                    0,
                                    0,
                                    MediaCodec.BUFFER_FLAG_END_OF_STREAM
                                )

                                inputDone = true
                            } else {
                                val presentationTimeUs = extractor.sampleTime

                                codec.queueInputBuffer(
                                    inputIndex,
                                    0,
                                    sampleSize,
                                    presentationTimeUs,
                                    0
                                )

                                extractor.advance()
                            }
                        }
                    }
                }

                when (val outputIndex = codec.dequeueOutputBuffer(bufferInfo, 10000)) {
                    MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        val outputFormat = codec.outputFormat

                        sourceSampleRate = getIntOrDefault(
                            outputFormat,
                            MediaFormat.KEY_SAMPLE_RATE,
                            sourceSampleRate
                        )

                        channelCount = getIntOrDefault(
                            outputFormat,
                            MediaFormat.KEY_CHANNEL_COUNT,
                            channelCount
                        )

                        if (
                            Build.VERSION.SDK_INT >= Build.VERSION_CODES.N &&
                            outputFormat.containsKey(MediaFormat.KEY_PCM_ENCODING)
                        ) {
                            pcmEncoding = outputFormat.getInteger(
                                MediaFormat.KEY_PCM_ENCODING
                            )
                        }
                    }

                    MediaCodec.INFO_TRY_AGAIN_LATER -> {
                        // Keep looping.
                    }

                    else -> {
                        if (outputIndex >= 0) {
                            val outputBuffer = codec.getOutputBuffer(outputIndex)

                            if (outputBuffer != null && bufferInfo.size > 0) {
                                outputBuffer.position(bufferInfo.offset)
                                outputBuffer.limit(bufferInfo.offset + bufferInfo.size)

                                val bytes = ByteArray(bufferInfo.size)
                                outputBuffer.get(bytes)

                                sourceFrameIndex = appendPcmBytes(
                                    bytes = bytes,
                                    sourceSampleRate = sourceSampleRate,
                                    channelCount = channelCount,
                                    pcmEncoding = pcmEncoding,
                                    outputSamples = outputSamples,
                                    sourceFrameIndex = sourceFrameIndex
                                )
                            }

                            val endOfStream =
                                bufferInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0

                            codec.releaseOutputBuffer(outputIndex, false)

                            if (endOfStream) {
                                outputDone = true
                            }
                        }
                    }
                }
            }

            val samples = outputSamples.toArray()

            val durationMs = if (metadataDurationMs > 0) {
                metadataDurationMs
            } else {
                ((samples.size.toDouble() / targetSampleRate) * 1000.0).toInt()
            }

            return DecodedAudio(
                samples = samples,
                sampleRate = targetSampleRate,
                durationMs = durationMs
            )
        } finally {
            try {
                codec?.stop()
            } catch (_: Throwable) {
            }

            try {
                codec?.release()
            } catch (_: Throwable) {
            }

            try {
                extractor.release()
            } catch (_: Throwable) {
            }
        }
    }

    private fun appendPcmBytes(
        bytes: ByteArray,
        sourceSampleRate: Int,
        channelCount: Int,
        pcmEncoding: Int,
        outputSamples: FloatList,
        sourceFrameIndex: Long
    ): Long {
        val safeChannels = max(1, channelCount)

        val bytesPerSample = when (pcmEncoding) {
            AudioFormat.ENCODING_PCM_FLOAT -> 4
            AudioFormat.ENCODING_PCM_8BIT -> 1
            else -> 2
        }

        val frameSize = bytesPerSample * safeChannels

        if (frameSize <= 0) return sourceFrameIndex

        val frameCount = bytes.size / frameSize
        val stride = max(1, sourceSampleRate / targetSampleRate)

        var frameIndex = sourceFrameIndex

        for (frame in 0 until frameCount) {
            var mono = 0.0f

            for (channel in 0 until safeChannels) {
                val offset = frame * frameSize + channel * bytesPerSample

                mono += readSample(
                    bytes = bytes,
                    offset = offset,
                    pcmEncoding = pcmEncoding
                )
            }

            mono /= safeChannels.toFloat()

            if (frameIndex % stride == 0L) {
                outputSamples.add(mono.coerceIn(-1.0f, 1.0f))
            }

            frameIndex++
        }

        return frameIndex
    }

    private fun readSample(
        bytes: ByteArray,
        offset: Int,
        pcmEncoding: Int
    ): Float {
        if (offset < 0 || offset >= bytes.size) return 0.0f

        return when (pcmEncoding) {
            AudioFormat.ENCODING_PCM_FLOAT -> {
                if (offset + 4 > bytes.size) return 0.0f

                ByteBuffer.wrap(bytes, offset, 4)
                    .order(ByteOrder.LITTLE_ENDIAN)
                    .float
                    .coerceIn(-1.0f, 1.0f)
            }

            AudioFormat.ENCODING_PCM_8BIT -> {
                (((bytes[offset].toInt() and 0xFF) - 128) / 128.0f)
                    .coerceIn(-1.0f, 1.0f)
            }

            else -> {
                if (offset + 2 > bytes.size) return 0.0f

                val low = bytes[offset].toInt() and 0xFF
                val high = bytes[offset + 1].toInt()
                val value = ((high shl 8) or low).toShort()

                (value / 32768.0f).coerceIn(-1.0f, 1.0f)
            }
        }
    }

    private fun detectChord(
        samples: FloatArray,
        start: Int,
        length: Int,
        sampleRate: Int,
        candidates: List<ChordCandidate>
    ): ChordPick {
        val chroma = buildChroma(
            samples = samples,
            start = start,
            length = length,
            sampleRate = sampleRate
        )

        val totalEnergy = chroma.sum()

        if (totalEnergy <= 0.000001) {
            return ChordPick(
                chord = candidates.firstOrNull()?.name ?: "D",
                confidence = 35.0
            )
        }

        var bestCandidate = candidates.first()
        var bestScore = -999.0

        var secondScore = -999.0

        for (candidate in candidates) {
            val score = scoreCandidate(
                candidate = candidate,
                chroma = chroma,
                totalEnergy = totalEnergy
            )

            if (score > bestScore) {
                secondScore = bestScore
                bestScore = score
                bestCandidate = candidate
            } else if (score > secondScore) {
                secondScore = score
            }
        }

        val separation = bestScore - secondScore

        val confidence = ((separation * 220.0) + 45.0)
            .coerceIn(35.0, 92.0)

        return ChordPick(
            chord = bestCandidate.name,
            confidence = confidence
        )
    }

    private fun buildChroma(
        samples: FloatArray,
        start: Int,
        length: Int,
        sampleRate: Int
    ): DoubleArray {
        val chroma = DoubleArray(12)

        val safeLength = min(length, samples.size - start)

        if (safeLength <= 0) return chroma

        for (midi in 40..84) {
            val frequency = 440.0 * 2.0.pow((midi - 69) / 12.0)

            if (frequency >= sampleRate / 2.0) continue

            val amplitude = goertzel(
                samples = samples,
                start = start,
                length = safeLength,
                sampleRate = sampleRate,
                frequency = frequency
            )

            val pitchClass = floorMod(midi, 12)

            chroma[pitchClass] += amplitude
        }

        for (i in chroma.indices) {
            chroma[i] = ln(1.0 + chroma[i])
        }

        return chroma
    }

    private fun goertzel(
        samples: FloatArray,
        start: Int,
        length: Int,
        sampleRate: Int,
        frequency: Double
    ): Double {
        val omega = 2.0 * PI * frequency / sampleRate
        val coefficient = 2.0 * cos(omega)

        var q0: Double
        var q1 = 0.0
        var q2 = 0.0

        val end = min(samples.size, start + length)
        val actualLength = max(1, end - start)

        for (i in 0 until actualLength) {
            val sampleIndex = start + i

            val window = if (actualLength > 1) {
                0.5 - 0.5 * cos((2.0 * PI * i) / (actualLength - 1))
            } else {
                1.0
            }

            q0 = coefficient * q1 - q2 + samples[sampleIndex] * window
            q2 = q1
            q1 = q0
        }

        val power = q1 * q1 + q2 * q2 - coefficient * q1 * q2

        return sqrt(abs(power)) / actualLength
    }

    private fun scoreCandidate(
        candidate: ChordCandidate,
        chroma: DoubleArray,
        totalEnergy: Double
    ): Double {
        val root = chroma[candidate.root]
        val third = chroma[candidate.third]
        val fifth = chroma[candidate.fifth]

        val toneEnergy = root * 1.35 + third * 0.95 + fifth * 1.10
        val normalizedToneEnergy = toneEnergy / (totalEnergy + 0.0000001)
        val rootBoost = root / (totalEnergy + 0.0000001)

        return normalizedToneEnergy + rootBoost * 0.25
    }

    private fun buildDiatonicCandidates(key: String): List<ChordCandidate> {
        val root = noteIndex(key)

        val degreeIntervals = intArrayOf(0, 2, 4, 5, 7, 9)
        val isMinorDegree = booleanArrayOf(false, true, true, false, false, true)

        val candidates = ArrayList<ChordCandidate>()

        for (i in degreeIntervals.indices) {
            val chordRoot = floorMod(root + degreeIntervals[i], 12)
            val minor = isMinorDegree[i]

            val name = noteName(chordRoot) + if (minor) "m" else ""

            val third = if (minor) {
                floorMod(chordRoot + 3, 12)
            } else {
                floorMod(chordRoot + 4, 12)
            }

            val fifth = floorMod(chordRoot + 7, 12)

            candidates.add(
                ChordCandidate(
                    name = name,
                    root = chordRoot,
                    third = third,
                    fifth = fifth
                )
            )
        }

        return candidates
    }

    private fun noteIndex(note: String): Int {
        val clean = note
            .trim()
            .replace("♯", "#")
            .replace("♭", "b")
            .replace(Regex("[^A-Ga-g#b]"), "")

        return when (clean.lowercase()) {
            "c" -> 0
            "c#", "db" -> 1
            "d" -> 2
            "d#", "eb" -> 3
            "e" -> 4
            "f" -> 5
            "f#", "gb" -> 6
            "g" -> 7
            "g#", "ab" -> 8
            "a" -> 9
            "a#", "bb" -> 10
            "b" -> 11
            else -> 2
        }
    }

    private fun noteName(index: Int): String {
        val notes = arrayOf(
            "C",
            "C#",
            "D",
            "D#",
            "E",
            "F",
            "F#",
            "G",
            "G#",
            "A",
            "A#",
            "B"
        )

        return notes[floorMod(index, 12)]
    }

    private fun floorMod(value: Int, modulo: Int): Int {
        return ((value % modulo) + modulo) % modulo
    }

    private fun getIntOrDefault(
        format: MediaFormat,
        key: String,
        defaultValue: Int
    ): Int {
        return if (format.containsKey(key)) {
            format.getInteger(key)
        } else {
            defaultValue
        }
    }

    private fun readDurationMs(audioPath: String): Int {
        val retriever = MediaMetadataRetriever()

        return try {
            retriever.setDataSource(audioPath)

            retriever.extractMetadata(
                MediaMetadataRetriever.METADATA_KEY_DURATION
            )?.toIntOrNull() ?: 0
        } catch (_: Throwable) {
            0
        } finally {
            try {
                retriever.release()
            } catch (_: Throwable) {
            }
        }
    }
}

private data class DecodedAudio(
    val samples: FloatArray,
    val sampleRate: Int,
    val durationMs: Int
)

private data class ChordCandidate(
    val name: String,
    val root: Int,
    val third: Int,
    val fifth: Int
)

private data class ChordPick(
    val chord: String,
    val confidence: Double
)

private class FloatList {
    private var data = FloatArray(16384)
    var size: Int = 0
        private set

    fun add(value: Float) {
        if (size >= data.size) {
            data = data.copyOf(data.size * 2)
        }

        data[size] = value
        size++
    }

    fun toArray(): FloatArray {
        return data.copyOf(size)
    }
}