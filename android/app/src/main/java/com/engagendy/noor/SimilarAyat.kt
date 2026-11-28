package com.engagendy.noor

import android.content.Context
import org.json.JSONObject

/// Commonly confused ("similar", mutashabihat) ayat, as REFERENCES ONLY —
/// port of Core/ContentDB/SimilarAyat.swift. The data is `mutashabihat.json`
/// (assets; byte-identical to the iOS copy, SHA-256 pinned in
/// SimilarAyatTest), built by Tools/build_mutashabihat.py from
/// Waqar144/Quran_Mutashabihat_Data (CC0 1.0, "based on the work of Qari
/// Idrees Al Asim (late)"). No Quran text lives in it: the ayat shown are
/// always read from the verified Quran DB. The list is NOT exhaustive.
class SimilarAyat private constructor(
    private val bySurah: Map<Int, List<Entry>>,
    val sourceTag: String,
    val blockCount: Int,
    val edgeCount: Int,
) {
    /// A run of one or more consecutive ayat inside one surah. `ctx`: the
    /// original data wants the ayah that FOLLOWS the block shown as context.
    data class Block(val surahId: Int, val from: Int, val to: Int, val ctx: Boolean = false) {
        val isSingle get() = from == to
        fun contains(surah: Int, ayah: Int) = surahId == surah && ayah in from..to
        /// The ayah after this block, or null at the surah's last ayah.
        fun nextAyah(surahAyahCount: Int): Int? = if (to < surahAyahCount) to + 1 else null
    }

    class Entry(val block: Block, val similar: List<Block>)

    /// `span`: union of every source block containing the ayah. `similar`:
    /// deduplicated, ordered by surah then ayah.
    data class Lookup(val span: Block, val similar: List<Block>)

    val entries: List<Entry> get() = bySurah.keys.sorted().flatMap { bySurah.getValue(it) }

    /// Similar blocks for ANY ayah of a block (the middle of a run included).
    fun lookup(surah: Int, ayah: Int): Lookup? {
        val hits = (bySurah[surah] ?: return null).filter { it.block.contains(surah, ayah) }
        if (hits.isEmpty()) return null
        val merged = LinkedHashMap<Triple<Int, Int, Int>, Boolean>()
        for (hit in hits) for (b in hit.similar) {
            val id = Triple(b.surahId, b.from, b.to)
            merged[id] = (merged[id] ?: false) || b.ctx
        }
        val similar = merged.map { (id, ctx) -> Block(id.first, id.second, id.third, ctx) }
            .sortedWith(compareBy({ it.surahId }, { it.from }, { it.to }))
        val span = Block(surah, hits.minOf { it.block.from }, hits.maxOf { it.block.to })
        return Lookup(span, similar)
    }

    /// "Similar ayat (n)": how many similar blocks an ayah has (0 = none).
    fun count(surah: Int, ayah: Int): Int = lookup(surah, ayah)?.similar?.size ?: 0

    companion object {
        const val VERSION = 1
        const val ASSET = "mutashabihat.json"

        @Volatile private var cached: SimilarAyat? = null

        /// Reads the bundled table once (blocking IO: call off-main the first
        /// time; afterwards it is a field read). Null if missing or corrupt.
        fun get(context: Context): SimilarAyat? = cached ?: synchronized(this) {
            cached ?: runCatching {
                parse(context.applicationContext.assets.open(ASSET).use { it.readBytes() }
                    .toString(Charsets.UTF_8))
            }.getOrNull().also { cached = it }
        }

        /// Already-loaded table (no IO) — what composition reads; null until
        /// `get` has run once off-main.
        fun loaded(): SimilarAyat? = cached

        fun parse(json: String): SimilarAyat {
            val root = JSONObject(json)
            require(root.getInt("version") == VERSION) { "unsupported version" }
            val ayat = root.getJSONObject("ayat")
            val table = HashMap<Int, MutableList<Entry>>()
            var edges = 0
            var blocks = 0
            for (key in ayat.keys().asSequence().sorted()) {
                val block = parseKey(key) ?: throw IllegalArgumentException(key)
                val rows = ayat.getJSONArray(key)
                val similar = (0 until rows.length()).map { i ->
                    val row = rows.getJSONObject(i)
                    val b = Block(row.getInt("s"), row.getInt("from"), row.getInt("to"),
                                  row.optBoolean("ctx", false))
                    require(b.from <= b.to) { key }
                    b
                }
                table.getOrPut(block.surahId) { mutableListOf() }.add(Entry(block, similar))
                edges += similar.size
                blocks++
            }
            return SimilarAyat(table, root.getString("source"), blocks, edges)
        }

        /// "2:58-58" → block.
        internal fun parseKey(key: String): Block? {
            val halves = key.split(":")
            if (halves.size != 2) return null
            val surah = halves[0].toIntOrNull() ?: return null
            val range = halves[1].split("-")
            if (range.size != 2) return null
            val from = range[0].toIntOrNull() ?: return null
            val to = range[1].toIntOrNull() ?: return null
            return if (from <= to) Block(surah, from, to) else null
        }
    }
}
