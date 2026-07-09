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
import kotlin.math.roundToInt
import kotlin.math.sqrt

class OfflineChordAnalyzer(private val context: Context) {
    private val targetSampleRate = 11025
    private val maxAnalysisSeconds = 900

    fun analyze(
        audioPath: String,
        songUid: String,
        key: String,
        bpm: Int,
        beatsPerBar: Int,
        blockDensity: String = "detailed"
    ): Map<String, Any> {
        val file = File(audioPath)

        if (!file.exists()) {
            throw IllegalArgumentException("Audio file was not found: $audioPath")
        }

        val decoded = decodeToMonoSamples(audioPath)

        if (decoded.samples.size < targetSampleRate) {
            throw IllegalStateException("Audio is too short or could not be decoded.")
        }

        val safeBeatsPerBar = if (beatsPerBar in 2..12) beatsPerBar else 4
        val guideBpm = if (bpm in 40..220) bpm.toDouble() else 72.0
        val guideKey = normalizeKeyName(key)

        val bpmEstimate = estimateBpm(
            samples = decoded.samples,
            sampleRate = decoded.sampleRate,
            guideBpm = guideBpm
        )

        val detectedBpm = bpmEstimate.bpm.coerceIn(40.0, 220.0)
        val keyEstimate = estimateKey(
            samples = decoded.samples,
            sampleRate = decoded.sampleRate,
            guideKey = guideKey
        )

        val detectedKey = keyEstimate.key
        val barMs = ((60000.0 / detectedBpm) * safeBeatsPerBar)
            .coerceIn(900.0, 6500.0)
        val beatMs = (60000.0 / detectedBpm).coerceIn(250.0, 1500.0)

        val estimatedBars = max(
            1,
            (decoded.durationMs / barMs).roundToInt()
        )

        val density = normalizeBlockDensity(blockDensity)
        val keepRepeatedBlocks = density != "changes"
        val blockMs = when (density) {
            "beat" -> beatMs
            "detailed" -> barMs / 2.0
            else -> barMs
        }.coerceIn(250.0, 6500.0)

        val windowMs = when (density) {
            "beat" -> max(beatMs * 2.2, 900.0)
            "detailed" -> max(barMs * 0.95, 1100.0)
            else -> barMs
        }.coerceIn(900.0, 4200.0)
        val stepMs = blockMs

        val windowSamples = max(
            4096,
            ((windowMs / 1000.0) * decoded.sampleRate).roundToInt()
        )

        val stepSamples = max(
            2048,
            ((stepMs / 1000.0) * decoded.sampleRate).roundToInt()
        )

        val candidates = buildChordCandidates(detectedKey)
        val rawFrames = ArrayList<AnalysisFrame>()

        var start = 0

        while (start + 2048 < decoded.samples.size) {
            val length = min(windowSamples, decoded.samples.size - start)
            val timeMs = ((start.toDouble() / decoded.sampleRate) * 1000.0).roundToInt()

            val pick = detectChord(
                samples = decoded.samples,
                start = start,
                length = length,
                sampleRate = decoded.sampleRate,
                candidates = candidates,
                songKey = detectedKey
            )

            if (pick.chord.isNotBlank()) {
                rawFrames.add(
                    AnalysisFrame(
                        timeMs = quantizeToBeat(timeMs, beatMs),
                        pick = pick
                    )
                )
            }

            start += stepSamples
        }

        val frames = smoothFrames(
            frames = rawFrames,
            beatMs = beatMs,
            barMs = barMs,
            keepRepeatedBlocks = keepRepeatedBlocks
        )

        val markers = ArrayList<Map<String, Any>>()
        var lastChord = ""
        var index = 0

        for (frame in frames) {
            val chord = frame.pick.chord.trim()

            if (chord.isBlank()) continue
            if (!keepRepeatedBlocks && sameChordForDisplay(chord, lastChord)) continue

            val confidence = frame.pick.confidence.coerceIn(35.0, 97.0)
            val confidenceInt = confidence.roundToInt().coerceIn(1, 99)
            val status = when {
                confidenceInt >= 90 -> "High Confidence"
                confidenceInt >= 78 -> "Good Draft"
                else -> "Needs Review"
            }

            val keyWarning = if (frame.pick.keyFit < 45) " • outside key check" else ""
            val densityNote = when (density) {
                "beat" -> " • beat blocks"
                "detailed" -> " • detailed blocks"
                else -> ""
            }

            markers.add(
                hashMapOf(
                    "id" to "offline_${songUid}_${index}_${frame.timeMs}",
                    "timeMs" to frame.timeMs,
                    "chord" to chord,
                    "note" to "$status • Offline $confidenceInt%$densityNote$keyWarning",
                    "confidence" to confidence,
                    "source" to "offline_native_v2"
                )
            )

            lastChord = chord
            index++
        }

        if (markers.isEmpty()) {
            val fallbackChord = noteName(noteIndex(detectedKey))

            markers.add(
                hashMapOf(
                    "id" to "offline_${songUid}_fallback_0",
                    "timeMs" to 0,
                    "chord" to fallbackChord,
                    "note" to "Needs Review • Offline 35% • fallback chord",
                    "confidence" to 35.0,
                    "source" to "offline_native_v2"
                )
            )
        }

        return hashMapOf(
            "durationMs" to decoded.durationMs,
            "sampleRate" to decoded.sampleRate,
            "mode" to "offline_native_v2",
            "keyGuide" to guideKey,
            "bpmGuide" to guideBpm.roundToInt(),
            "beatsPerBar" to safeBeatsPerBar,
            "detectedBpm" to detectedBpm,
            "timelineBpm" to detectedBpm,
            "estimatedBars" to estimatedBars,
            "detectedKey" to detectedKey,
            "bpmConfidence" to bpmEstimate.confidence,
            "keyConfidence" to keyEstimate.confidence,
            "blockDensity" to density,
            "blockMs" to blockMs,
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

                            val sampleSize = extractor.readSampleData(inputBuffer, 0)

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
                                codec.queueInputBuffer(
                                    inputIndex,
                                    0,
                                    sampleSize,
                                    extractor.sampleTime,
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
                ((samples.size.toDouble() / targetSampleRate) * 1000.0).roundToInt()
            }

            return DecodedAudio(
                samples = normalizeSamples(samples),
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
        val stride = max(1, (sourceSampleRate.toDouble() / targetSampleRate).roundToInt())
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

    private fun normalizeSamples(samples: FloatArray): FloatArray {
        if (samples.isEmpty()) return samples

        var peak = 0.0f

        for (sample in samples) {
            peak = max(peak, abs(sample))
        }

        if (peak < 0.0001f || peak <= 0.98f) return samples

        val gain = 0.98f / peak
        val output = FloatArray(samples.size)

        for (i in samples.indices) {
            output[i] = (samples[i] * gain).coerceIn(-1.0f, 1.0f)
        }

        return output
    }

    private fun estimateBpm(
        samples: FloatArray,
        sampleRate: Int,
        guideBpm: Double
    ): BpmEstimate {
        val frameSize = 1024
        val hop = 512
        val frameCount = max(0, (samples.size - frameSize) / hop)

        if (frameCount < 12) {
            return BpmEstimate(guideBpm.coerceIn(40.0, 220.0), 0.35)
        }

        val envelope = DoubleArray(frameCount)
        var previousEnergy = 0.0

        for (frame in 0 until frameCount) {
            val start = frame * hop
            var energy = 0.0

            for (i in 0 until frameSize) {
                val sample = samples[start + i].toDouble()
                energy += sample * sample
            }

            energy = sqrt(energy / frameSize)
            envelope[frame] = max(0.0, energy - previousEnergy)
            previousEnergy = energy * 0.92 + previousEnergy * 0.08
        }

        val mean = envelope.average().coerceAtLeast(0.0000001)
        for (i in envelope.indices) {
            envelope[i] = max(0.0, envelope[i] - mean * 0.55)
        }

        var bestBpm = guideBpm.coerceIn(55.0, 180.0)
        var bestScore = -1.0
        var secondScore = -1.0

        for (bpm in 55..180) {
            val lag = ((60.0 / bpm) * sampleRate / hop).roundToInt()
            if (lag < 2 || lag >= envelope.size / 2) continue

            var score = 0.0
            var count = 0

            for (i in lag until envelope.size) {
                score += envelope[i] * envelope[i - lag]
                count++
            }

            if (count <= 0) continue

            score /= count

            val guideFamily = listOf(guideBpm, guideBpm * 2.0, guideBpm / 2.0)
            if (guideFamily.any { abs(it - bpm) <= 4.5 }) {
                score *= 1.05
            }

            if (bpm in 68..156) {
                score *= 1.02
            }

            if (score > bestScore) {
                secondScore = bestScore
                bestScore = score
                bestBpm = bpm.toDouble()
            } else if (score > secondScore) {
                secondScore = score
            }
        }

        if (bestScore <= 0.0) {
            return BpmEstimate(guideBpm.coerceIn(40.0, 220.0), 0.40)
        }

        val separation = if (secondScore > 0.0) {
            (bestScore - secondScore) / bestScore
        } else {
            0.40
        }

        val confidence = (0.55 + separation * 1.35).coerceIn(0.50, 0.96)

        return BpmEstimate(bestBpm, confidence)
    }

    private fun estimateKey(
        samples: FloatArray,
        sampleRate: Int,
        guideKey: String
    ): KeyEstimate {
        val maxSamples = min(samples.size, sampleRate * 90)
        val chunkSamples = max(sampleRate * 4, 32768)
        val stepSamples = max(sampleRate * 8, chunkSamples)
        val chroma = DoubleArray(12)

        var start = 0
        var chunkCount = 0

        while (start + 4096 < maxSamples) {
            val length = min(chunkSamples, maxSamples - start)
            val frame = buildChroma(
                samples = samples,
                start = start,
                length = length,
                sampleRate = sampleRate
            )

            for (i in 0 until 12) {
                chroma[i] += frame.total[i]
            }

            chunkCount++
            start += stepSamples
        }

        if (chunkCount <= 0 || chroma.sum() <= 0.000001) {
            return KeyEstimate(guideKey, 0.45)
        }

        val majorProfile = doubleArrayOf(
            6.35, 2.23, 3.48, 2.33, 4.38, 4.09,
            2.52, 5.19, 2.39, 3.66, 2.29, 2.88
        )

        var bestRoot = noteIndex(guideKey)
        var bestScore = -999999.0
        var secondScore = -999999.0

        for (root in 0 until 12) {
            var score = 0.0

            for (i in 0 until 12) {
                score += chroma[floorMod(root + i, 12)] * majorProfile[i]
            }

            if (root == noteIndex(guideKey)) {
                score *= 1.03
            }

            if (score > bestScore) {
                secondScore = bestScore
                bestScore = score
                bestRoot = root
            } else if (score > secondScore) {
                secondScore = score
            }
        }

        val confidence = if (bestScore <= 0.0) {
            0.45
        } else {
            (0.50 + ((bestScore - secondScore) / bestScore) * 1.80)
                .coerceIn(0.50, 0.95)
        }

        return KeyEstimate(noteName(bestRoot), confidence)
    }

    private fun detectChord(
        samples: FloatArray,
        start: Int,
        length: Int,
        sampleRate: Int,
        candidates: List<ChordCandidate>,
        songKey: String
    ): ChordPick {
        val chroma = buildChroma(
            samples = samples,
            start = start,
            length = length,
            sampleRate = sampleRate
        )

        val totalEnergy = chroma.total.sum()

        if (totalEnergy <= 0.000001) {
            return ChordPick(
                chord = noteName(noteIndex(songKey)),
                confidence = 35.0,
                score = 0.0,
                keyFit = 50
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

        val separation = (bestScore - secondScore).coerceAtLeast(0.0)
        val energyQuality = (totalEnergy / (totalEnergy + 2.0)).coerceIn(0.0, 1.0)

        val confidence = ((separation * 185.0) + 48.0 + energyQuality * 10.0 + bestCandidate.keyFit * 0.055)
            .coerceIn(35.0, 97.0)

        return ChordPick(
            chord = bestCandidate.name,
            confidence = confidence,
            score = bestScore,
            keyFit = bestCandidate.keyFit
        )
    }

    private fun buildChroma(
        samples: FloatArray,
        start: Int,
        length: Int,
        sampleRate: Int
    ): ChromaFrame {
        val total = DoubleArray(12)
        val bass = DoubleArray(12)
        val safeLength = min(length, samples.size - start)

        if (safeLength <= 0) return ChromaFrame(total = total, bass = bass)

        for (midi in 36..84) {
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
            val weighted = amplitude * when {
                midi < 48 -> 0.85
                midi < 60 -> 1.15
                else -> 1.0
            }

            total[pitchClass] += weighted

            if (midi in 36..55) {
                bass[pitchClass] += amplitude
            }
        }

        for (i in 0 until 12) {
            total[i] = ln(1.0 + total[i])
            bass[i] = ln(1.0 + bass[i])
        }

        return ChromaFrame(total = total, bass = bass)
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
        chroma: ChromaFrame,
        totalEnergy: Double
    ): Double {
        var toneEnergy = 0.0
        var nonToneEnergy = 0.0

        val toneSet = candidate.tones.toSet()

        for (i in 0 until 12) {
            if (toneSet.contains(i)) {
                toneEnergy += chroma.total[i] * if (i == candidate.root) 1.30 else 1.0
            } else {
                nonToneEnergy += chroma.total[i]
            }
        }

        val normalizedToneEnergy = toneEnergy / (totalEnergy + 0.0000001)
        val nonTonePenalty = nonToneEnergy / (totalEnergy + 0.0000001)
        val rootBoost = chroma.total[candidate.root] / (totalEnergy + 0.0000001)
        val bassTotal = chroma.bass.sum() + 0.0000001
        val bassRootBoost = chroma.bass[candidate.root] / bassTotal
        val keyBias = candidate.keyFit / 100.0

        return normalizedToneEnergy * 1.35 -
            nonTonePenalty * 0.22 +
            rootBoost * 0.22 +
            bassRootBoost * 0.16 +
            keyBias * 0.10
    }

    private fun buildChordCandidates(key: String): List<ChordCandidate> {
        val keyRoot = noteIndex(key)
        val candidates = ArrayList<ChordCandidate>()
        val seen = HashSet<String>()

        fun addCandidate(root: Int, minor: Boolean, keyFit: Int) {
            val fixedRoot = floorMod(root, 12)
            val name = noteName(fixedRoot) + if (minor) "m" else ""

            if (seen.contains(name)) return

            seen.add(name)

            val third = if (minor) {
                floorMod(fixedRoot + 3, 12)
            } else {
                floorMod(fixedRoot + 4, 12)
            }

            val fifth = floorMod(fixedRoot + 7, 12)

            candidates.add(
                ChordCandidate(
                    name = name,
                    root = fixedRoot,
                    tones = intArrayOf(fixedRoot, third, fifth),
                    keyFit = keyFit.coerceIn(1, 100)
                )
            )
        }

        val degreeIntervals = intArrayOf(0, 2, 4, 5, 7, 9)
        val isMinorDegree = booleanArrayOf(false, true, true, false, false, true)
        val keyFits = intArrayOf(99, 91, 86, 97, 98, 96)

        for (i in degreeIntervals.indices) {
            addCandidate(
                root = keyRoot + degreeIntervals[i],
                minor = isMinorDegree[i],
                keyFit = keyFits[i]
            )
        }

        // Common worship colors: V/V, bVII, VI major, iv minor.
        addCandidate(keyRoot + 2, minor = false, keyFit = 82)
        addCandidate(keyRoot + 10, minor = false, keyFit = 72)
        addCandidate(keyRoot + 9, minor = false, keyFit = 60)
        addCandidate(keyRoot + 5, minor = true, keyFit = 62)

        // Keep a full fallback vocabulary so the analyzer can still find songs
        // that are not perfectly diatonic.
        for (root in 0 until 12) {
            addCandidate(root, minor = false, keyFit = keyFitScore(root, false, keyRoot))
            addCandidate(root, minor = true, keyFit = keyFitScore(root, true, keyRoot))
        }

        return candidates
    }

    private fun keyFitScore(
        root: Int,
        minor: Boolean,
        keyRoot: Int
    ): Int {
        val interval = floorMod(root - keyRoot, 12)

        if (!minor && interval == 0) return 98
        if (!minor && interval == 5) return 96
        if (!minor && interval == 7) return 96
        if (minor && interval == 9) return 95
        if (minor && interval == 2) return 90
        if (minor && interval == 4) return 86
        if (!minor && interval == 2) return 82
        if (!minor && interval == 10) return 72
        if (!minor && interval == 9) return 58
        if (minor && interval == 5) return 60

        return 38
    }

    private fun smoothFrames(
        frames: List<AnalysisFrame>,
        beatMs: Double,
        barMs: Double,
        keepRepeatedBlocks: Boolean
    ): List<AnalysisFrame> {
        if (frames.size <= 2) return frames

        val cleaned = frames.toMutableList()

        for (i in 1 until cleaned.size - 1) {
            val previous = cleaned[i - 1]
            val current = cleaned[i]
            val next = cleaned[i + 1]

            if (
                sameChordForDisplay(previous.pick.chord, next.pick.chord) &&
                !sameChordForDisplay(previous.pick.chord, current.pick.chord) &&
                current.pick.confidence < 88.0
            ) {
                cleaned[i] = current.copy(
                    pick = current.pick.copy(
                        chord = previous.pick.chord,
                        confidence = max(current.pick.confidence, previous.pick.confidence - 3.0),
                        keyFit = previous.pick.keyFit
                    )
                )
            }
        }

        val output = ArrayList<AnalysisFrame>()

        for (frame in cleaned) {
            if (output.isEmpty()) {
                output.add(frame)
                continue
            }

            val previous = output.last()
            val close = abs(frame.timeMs - previous.timeMs) <= max(beatMs * 0.55, 450.0)

            if (!keepRepeatedBlocks && close && sameChordForDisplay(frame.pick.chord, previous.pick.chord)) {
                if (frame.pick.confidence > previous.pick.confidence) {
                    output[output.size - 1] = frame
                }
                continue
            }

            output.add(frame)
        }

        if (output.size <= 2) return output

        val finalOutput = ArrayList<AnalysisFrame>()
        var index = 0

        while (index < output.size) {
            val current = output[index]
            val nextIndex = index + 1

            if (
                nextIndex < output.size - 1 &&
                current.pick.confidence < 72.0 &&
                abs(output[nextIndex].timeMs - current.timeMs) < barMs * 0.65
            ) {
                index++
                continue
            }

            finalOutput.add(current)
            index++
        }

        return finalOutput
    }

    private fun normalizeBlockDensity(value: String): String {
        val clean = value.trim().lowercase()

        return when (clean) {
            "beat", "beats", "beat_blocks" -> "beat"
            "detailed", "detail", "half", "half_bar", "halfbar", "dense" -> "detailed"
            else -> "changes"
        }
    }

    private fun sameChordForDisplay(first: String, second: String): Boolean {
        if (first.isBlank() || second.isBlank()) return false
        return normalizeChordForCompare(first) == normalizeChordForCompare(second)
    }

    private fun normalizeChordForCompare(chord: String): String {
        val clean = chord
            .trim()
            .replace("♯", "#")
            .replace("♭", "b")
            .split("/")
            .first()

        val match = Regex("^([A-Ga-g](?:#|b)?)(.*)$").find(clean) ?: return clean.uppercase()
        val root = noteName(noteIndex(match.groupValues[1]))
        val suffix = match.groupValues[2].lowercase()
        val minor = suffix.startsWith("m") && !suffix.startsWith("maj")

        return root + if (minor) "m" else ""
    }

    private fun quantizeToBeat(timeMs: Int, beatMs: Double): Int {
        if (beatMs <= 0.0) return timeMs
        return (timeMs / beatMs).roundToInt() * beatMs.roundToInt()
    }

    private fun normalizeKeyName(value: String): String {
        val clean = value
            .trim()
            .replace("♯", "#")
            .replace("♭", "b")

        val match = Regex("^([A-Ga-g](?:#|b)?)").find(clean)

        return if (match == null) {
            "D"
        } else {
            noteName(noteIndex(match.groupValues[1]))
        }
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

private data class ChromaFrame(
    val total: DoubleArray,
    val bass: DoubleArray
)

private data class BpmEstimate(
    val bpm: Double,
    val confidence: Double
)

private data class KeyEstimate(
    val key: String,
    val confidence: Double
)

private data class ChordCandidate(
    val name: String,
    val root: Int,
    val tones: IntArray,
    val keyFit: Int
)

private data class ChordPick(
    val chord: String,
    val confidence: Double,
    val score: Double,
    val keyFit: Int
)

private data class AnalysisFrame(
    val timeMs: Int,
    val pick: ChordPick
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
