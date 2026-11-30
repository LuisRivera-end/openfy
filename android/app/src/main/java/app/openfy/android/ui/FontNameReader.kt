package app.openfy.android.ui

import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.charset.StandardCharsets

internal data class SfntFontInfo(
    val format: String,
    val family: String,
    val legacyFamily: String,
    val subfamily: String? = null,
    val weight: Int? = null
)

/**
 * Native twin of shared/utils/font-name.ts: parses the sfnt directory, `name`, and `OS/2` tables
 * of TTF and OTF files. Rejects .ttc/.otc font collections and malformed files.
 */
internal object FontNameReader {
    private const val SFNT_TTF_1 = 0x00010000
    private const val SFNT_TTF_TRUE = 0x74727565 // 'true'
    private const val SFNT_OTF = 0x4F54544F // 'OTTO'
    private const val SFNT_TTC = 0x74746366 // 'ttcf'

    fun parse(data: ByteArray): SfntFontInfo {
        if (data.size < 12) throw IllegalArgumentException("Font file is too small.")
        val buf = ByteBuffer.wrap(data).order(ByteOrder.BIG_ENDIAN)
        val sfntVersion = buf.getInt(0)
        if (sfntVersion == SFNT_TTC) throw IllegalArgumentException("Font collections (.ttc/.otc) are not supported.")
        val format = when (sfntVersion) {
            SFNT_TTF_1, SFNT_TTF_TRUE -> "ttf"
            SFNT_OTF -> "otf"
            else -> throw IllegalArgumentException("Unsupported font header.")
        }

        val numTables = buf.getShort(4).toInt() and 0xFFFF
        if (numTables == 0 || 12 + numTables * 16 > data.size) {
            throw IllegalArgumentException("Invalid sfnt table directory.")
        }

        var nameOffset = 0
        var nameLength = 0
        var os2Offset = 0
        var os2Length = 0
        for (i in 0 until numTables) {
            val entry = 12 + i * 16
            val tag = String(data, entry, 4, StandardCharsets.US_ASCII)
            val offset = buf.getInt(entry + 8).toLong() and 0xFFFFFFFFL
            val length = buf.getInt(entry + 12).toLong() and 0xFFFFFFFFL
            if (offset > data.size || length > data.size - offset) {
                throw IllegalArgumentException("Invalid sfnt table bounds for $tag.")
            }
            if (tag == "name") {
                nameOffset = offset.toInt()
                nameLength = length.toInt()
            } else if (tag == "OS/2") {
                os2Offset = offset.toInt()
                os2Length = length.toInt()
            }
        }
        if (nameOffset == 0 || nameLength < 6) throw IllegalArgumentException("Missing sfnt name table.")

        val count = buf.getShort(nameOffset + 2).toInt() and 0xFFFF
        val stringOffset = buf.getShort(nameOffset + 4).toInt() and 0xFFFF
        if (6 + count * 12 > nameLength || stringOffset > nameLength) {
            throw IllegalArgumentException("Invalid sfnt name records.")
        }

        val best = HashMap<Int, Pair<Int, String>>()
        for (i in 0 until count) {
            val rec = nameOffset + 6 + i * 12
            val platformId = buf.getShort(rec).toInt() and 0xFFFF
            val encodingId = buf.getShort(rec + 2).toInt() and 0xFFFF
            val languageId = buf.getShort(rec + 4).toInt() and 0xFFFF
            val nameId = buf.getShort(rec + 6).toInt() and 0xFFFF
            if (nameId != 1 && nameId != 2 && nameId != 16 && nameId != 17) continue
            val len = buf.getShort(rec + 8).toInt() and 0xFFFF
            val off = buf.getShort(rec + 10).toInt() and 0xFFFF
            if (len == 0 || stringOffset + off + len > nameLength) continue

            val start = nameOffset + stringOffset + off
            val (score, value) = when {
                platformId == 3 && (encodingId == 1 || encodingId == 10) ->
                    (if (languageId == 0x0409) 100 else 80) to String(data, start, len, StandardCharsets.UTF_16BE).trim()
                platformId == 0 ->
                    60 to String(data, start, len, StandardCharsets.UTF_16BE).trim()
                platformId == 1 && encodingId == 0 ->
                    (if (languageId == 0) 40 else 20) to String(data, start, len, StandardCharsets.ISO_8859_1).trim()
                else -> continue
            }
            if (value.isEmpty()) continue
            val prev = best[nameId]
            if (prev == null || score > prev.first) best[nameId] = score to value
        }

        val legacyFamily = best[1]?.second ?: best[16]?.second
        val family = best[16]?.second ?: best[1]?.second
        if (family.isNullOrBlank() || legacyFamily.isNullOrBlank()) {
            throw IllegalArgumentException("Font does not declare a family name.")
        }
        val subfamily = best[2]?.second ?: best[17]?.second
        val weight = if (os2Offset != 0 && os2Length >= 6) buf.getShort(os2Offset + 4).toInt() and 0xFFFF else null
        return SfntFontInfo(format = format, family = family, legacyFamily = legacyFamily, subfamily = subfamily, weight = weight)
    }
}
