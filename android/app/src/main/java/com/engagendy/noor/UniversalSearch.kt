package com.engagendy.noor

import android.content.Context
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray

/// One search for everything — the Android twin of iOS
/// `App/UniversalSearchView.swift` + `UniversalSearchLogic.swift`.
///
/// Every source is an EXISTING search (nothing is re-implemented here):
///  - surahs: `SearchText.surahNameMatches` / `parseReference` (as the Quran tab)
///  - ayat: `QuranDb.searchVerses`
///  - bookmarks: `BookmarkEntry.matches`
///  - hadith: `HadithLibrary.search`
///  - athkar: `searchAthkar`
///  - learn: `MatnSearchIndex`
///  - tafsir: `TafsirSearchIndex` over the packs already on the device
/// Each runs on its own coroutine, debounced; the whole batch is cancelled by
/// the next keystroke, and a section appears the moment its source finishes.

internal enum class SearchSection { SURAHS, AYAT, BOOKMARKS, HADITH, ATHKAR, LEARN, TAFSIR }

/// Where in the learning area a result lands: the same route strings and jump
/// targets `LearnScreen` already uses ("matn:<id>" + line, "tafsir"/"gharib"
/// + surah/ayah).
data class LearnStart(val route: String, val line: Int = 0, val surah: Int = 0, val ayah: Int = 0)

/// Where tapping a result goes; `MainActivity` turns it into tab + state.
internal sealed interface SearchRoute {
    data class Quran(val surah: Int, val ayah: Int?) : SearchRoute
    data class Hadith(val arabic: String, val reference: String) : SearchRoute
    data class Athkar(val title: String) : SearchRoute
    data class Learn(val start: LearnStart) : SearchRoute
}

internal sealed interface SearchBody {
    data class Title(val primary: String, val secondary: String?, val badge: Int?) : SearchBody
    data class Reference(val title: String) : SearchBody
    data class Snippet(
        val text: String, val reference: String, val isArabic: Boolean, val isQuran: Boolean,
    ) : SearchBody
}

internal data class SearchItem(val key: String, val body: SearchBody, val route: SearchRoute)

internal data class SectionResult(val items: List<SearchItem>, val truncated: Boolean = false)

/// Pure: top 3 per section until expanded.
internal object SearchSlicing {
    const val COLLAPSED = 3
    fun <T> visible(items: List<T>, expanded: Boolean): List<T> =
        if (expanded) items else items.take(COLLAPSED)

    /// How many results "Show all (n)" would reveal; 0 hides the row.
    fun hiddenCount(shown: Int, expanded: Boolean): Int =
        if (expanded) 0 else (shown - COLLAPSED).coerceAtLeast(0)
}

/// Pure: recent queries, most recent first, deduped the way search compares
/// (folded), capped at 8. Stored on the device only (never synced anywhere).
internal object RecentQueries {
    const val CAP = 8
    private const val KEY = "search.recent"

    fun adding(query: String, list: List<String>): List<String> {
        val q = query.trim()
        if (q.isEmpty()) return list
        val folded = SearchText.normalizeForSearch(q)
        return (listOf(q) + list.filter { SearchText.normalizeForSearch(it) != folded }).take(CAP)
    }

    fun load(context: Context): List<String> {
        val raw = KhatmahPlan.prefs(context).getString(KEY, null) ?: return emptyList()
        return runCatching {
            val a = JSONArray(raw)
            (0 until a.length()).map { a.getString(it) }.take(CAP)
        }.getOrDefault(emptyList())
    }

    /// Call from click handlers only, never from composition.
    fun save(context: Context, list: List<String>) {
        KhatmahPlan.prefs(context).edit().putString(KEY, JSONArray(list.take(CAP)).toString()).apply()
    }
}

/// Bundled corpora folded once and reused across queries (built off-main,
/// from the section coroutines).
private class SearchCorpora(private val context: Context) {
    val matns by lazy { MatnStore.load(context).map { it to MatnSearchIndex(it) } }
    val athkar by lazy { AthkarStore.load(context) }
    val slugs by lazy { learnSearchSlugs(context) }
    private var tafsirVersion = -1
    private var tafsirIndexes: List<TafsirSearchIndex> = emptyList()

    /// Rebuilt only when a pack was downloaded or a surah cached since.
    @Synchronized
    fun tafsir(version: Int): List<TafsirSearchIndex> {
        if (version != tafsirVersion) {
            tafsirIndexes = slugs.map { TafsirSearchIndex.build(context, it) }
            tafsirVersion = version
        }
        return tafsirIndexes
    }
}

private fun surahLabel(s: Surah) = s.displayName()

private fun ref(surah: Int, ayah: Int) = "${surah.localizedDigits()}:${ayah.localizedDigits()}"

@Composable
internal fun UniversalSearchScreen(
    onClose: () -> Unit,
    onOpen: (SearchRoute) -> Unit,
    modifier: Modifier = Modifier,
) {
    val context = LocalContext.current
    // Re-derive when the app language flips (names, digits).
    val localeKey = NoorLocale.choice
    var query by rememberSaveable { mutableStateOf("") }
    val trimmed = query.trim()
    var recents by remember { mutableStateOf(RecentQueries.load(context)) }
    val results = remember { mutableStateMapOf<SearchSection, SectionResult>() }
    var pending by remember { mutableStateOf(emptySet<SearchSection>()) }
    var expanded by rememberSaveable(saver = intSetStateSaver) { mutableStateOf(setOf<Int>()) }
    val corpora = remember { SearchCorpora(context) }
    val surahs = remember { QuranDb.get(context).surahs() }
    val normalizedQuery = remember(trimmed) { SearchText.normalizeForSearch(trimmed) }
    val focus = remember { FocusRequester() }

    BackHandler(enabled = query.isNotEmpty()) { query = "" }
    LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }

    LaunchedEffect(trimmed, localeKey) {
        if (trimmed.isEmpty()) {
            results.clear(); pending = emptySet(); expanded = emptySet()
            return@LaunchedEffect
        }
        // Debounce. Old results stay up while the user is still typing.
        delay(250)
        results.clear(); expanded = emptySet()
        pending = SearchSection.entries.toSet()
        val bookmarks = BookmarkStore.data.bookmarks
        val tafsirVersion = TafsirPacks.cacheVersion
        // One coroutine per source: cancelled with this effect on the next
        // keystroke, and each publishes as soon as it finishes.
        coroutineScope {
            SearchSection.entries.forEach { section ->
                launch {
                    val result = withContext(Dispatchers.IO) {
                        runSection(context, section, trimmed, surahs, bookmarks, corpora, tafsirVersion)
                    }
                    results[section] = result
                    pending = pending - section
                }
            }
        }
    }

    fun open(route: SearchRoute) {
        // Writes happen in the click handler, not in composition.
        recents = RecentQueries.adding(trimmed, recents)
        RecentQueries.save(context, recents)
        onOpen(route)
    }

    Column(modifier.fillMaxSize()) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier.fillMaxWidth().padding(start = 16.dp, end = 4.dp, top = 8.dp, bottom = 8.dp)
        ) {
            NoorSearchField(
                value = query,
                onValueChange = { query = it },
                hint = stringResource(R.string.usearch_hint),
                focusRequester = focus,
                modifier = Modifier.weight(1f))
            Text(stringResource(R.string.usearch_close), fontSize = 16.sp,
                 fontWeight = FontWeight.SemiBold, color = NoorColor.accentPrimary,
                 modifier = Modifier
                     .padding(horizontal = 4.dp)
                     .clip(RoundedCornerShape(10.dp))
                     .clickable(onClick = onClose)
                     .heightIn(min = 48.dp)
                     .padding(horizontal = 12.dp, vertical = 12.dp))
        }
        LazyColumn(Modifier.fillMaxSize()) {
            if (trimmed.isEmpty()) {
                if (recents.isNotEmpty()) {
                    item(key = "recentHead") {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween,
                            modifier = Modifier.fillMaxWidth()
                                .padding(start = 20.dp, end = 8.dp, top = 8.dp)
                        ) {
                            Text(stringResource(R.string.usearch_recent), fontSize = 13.sp,
                                 fontWeight = FontWeight.SemiBold, color = NoorColor.inkSecondary)
                            Text(stringResource(R.string.usearch_clear), fontSize = 14.sp,
                                 color = NoorColor.accentPrimary,
                                 modifier = Modifier
                                     .clip(RoundedCornerShape(10.dp))
                                     .clickable {
                                         recents = emptyList()
                                         RecentQueries.save(context, recents)
                                     }
                                     .heightIn(min = 48.dp)
                                     .padding(horizontal = 12.dp, vertical = 14.dp))
                        }
                    }
                    items(recents, key = { "recent.$it" }) { recent ->
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable { query = recent }
                                .heightIn(min = 48.dp)
                                .padding(horizontal = 20.dp)
                        ) {
                            Icon(painterResource(R.drawable.ic_clock), contentDescription = null,
                                 tint = NoorColor.inkSecondary, modifier = Modifier.size(18.dp))
                            Text(recent, fontSize = 16.sp, color = NoorColor.inkPrimary,
                                 modifier = Modifier.padding(start = 12.dp))
                        }
                    }
                }
            } else {
                SearchSection.entries.forEach { section ->
                    val result = results[section] ?: return@forEach
                    if (result.items.isEmpty()) return@forEach
                    val isExpanded = section.ordinal in expanded
                    item(key = "head.$section") {
                        Row(
                            horizontalArrangement = Arrangement.SpaceBetween,
                            modifier = Modifier.fillMaxWidth()
                                .padding(horizontal = 20.dp, vertical = 10.dp)
                        ) {
                            Text(sectionTitle(section), fontSize = 13.sp,
                                 fontWeight = FontWeight.SemiBold, color = NoorColor.inkSecondary,
                                 modifier = Modifier.weight(1f))
                            Text(result.items.size.localizedDigits() +
                                     if (result.truncated) "+" else "",
                                 fontSize = 13.sp, color = NoorColor.inkSecondary)
                        }
                    }
                    items(SearchSlicing.visible(result.items, isExpanded),
                          key = { "row.$section.${it.key}" }) { item ->
                        SearchItemRow(item, normalizedQuery) { open(item.route) }
                    }
                    val hidden = SearchSlicing.hiddenCount(result.items.size, isExpanded)
                    if (hidden > 0) {
                        item(key = "more.$section") {
                            Text(
                                stringResource(R.string.usearch_show_all,
                                               result.items.size.localizedDigits()),
                                fontSize = 15.sp, fontWeight = FontWeight.SemiBold,
                                color = NoorColor.accentPrimary,
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable { expanded = expanded + section.ordinal }
                                    .heightIn(min = 48.dp)
                                    .padding(horizontal = 20.dp, vertical = 14.dp))
                        }
                    }
                }
                if (pending.isNotEmpty()) {
                    item(key = "spinner") {
                        val label = stringResource(R.string.usearch_searching)
                        Box(Modifier.fillMaxWidth().padding(16.dp), Alignment.Center) {
                            CircularProgressIndicator(
                                color = NoorColor.accentPrimary, strokeWidth = 2.dp,
                                modifier = Modifier.size(24.dp)
                                    .semantics { contentDescription = label })
                        }
                    }
                } else if (results.values.none { it.items.isNotEmpty() }) {
                    item(key = "none") {
                        Column(
                            horizontalAlignment = Alignment.CenterHorizontally,
                            modifier = Modifier.fillMaxWidth().padding(vertical = 40.dp, horizontal = 24.dp)
                        ) {
                            Text(stringResource(R.string.usearch_none), fontSize = 17.sp,
                                 fontWeight = FontWeight.SemiBold, color = NoorColor.inkPrimary)
                            Text(stringResource(R.string.usearch_none_hint), fontSize = 13.sp,
                                 color = NoorColor.inkSecondary, textAlign = TextAlign.Center,
                                 modifier = Modifier.padding(top = 6.dp))
                        }
                    }
                }
            }
            item(key = "tail") { Spacer(Modifier.height(28.dp)) }
        }
    }
}

@Composable
private fun sectionTitle(section: SearchSection): String = stringResource(
    when (section) {
        SearchSection.SURAHS -> R.string.usearch_surahs
        SearchSection.AYAT -> R.string.usearch_ayat
        SearchSection.BOOKMARKS -> R.string.usearch_bookmarks
        SearchSection.HADITH -> R.string.usearch_hadith
        SearchSection.ATHKAR -> R.string.usearch_athkar
        SearchSection.LEARN -> R.string.usearch_learn
        SearchSection.TAFSIR -> R.string.usearch_tafsir
    })

@Composable
private fun SearchItemRow(item: SearchItem, normalizedQuery: String, onClick: () -> Unit) {
    when (val body = item.body) {
        is SearchBody.Title -> {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier
                    .fillMaxWidth()
                    .clickable(onClick = onClick)
                    .heightIn(min = 48.dp)
                    .padding(horizontal = 20.dp, vertical = 8.dp)
            ) {
                if (body.badge != null) {
                    Text(body.badge.localizedDigits(), fontSize = 12.sp,
                         fontWeight = FontWeight.SemiBold, color = NoorColor.accentGold,
                         textAlign = TextAlign.Center,
                         modifier = Modifier.padding(end = 12.dp).size(30.dp)
                             .background(NoorColor.accentGold.copy(alpha = 0.10f),
                                         RoundedCornerShape(6.dp))
                             .padding(top = 6.dp))
                }
                Column(Modifier.weight(1f)) {
                    Text(body.primary, fontSize = 16.sp, fontWeight = FontWeight.SemiBold,
                         color = NoorColor.inkPrimary)
                    if (body.secondary != null) {
                        Text(body.secondary, fontSize = 12.sp, color = NoorColor.inkSecondary,
                             maxLines = 2, overflow = TextOverflow.Ellipsis)
                    }
                }
            }
            HorizontalDivider(color = NoorColor.inkPrimary.copy(alpha = 0.06f))
        }
        is SearchBody.Reference -> {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier
                    .fillMaxWidth()
                    .clickable(onClick = onClick)
                    .heightIn(min = 48.dp)
                    .padding(horizontal = 20.dp, vertical = 8.dp)
            ) {
                Icon(painterResource(NoorIcons.chevronForward()), contentDescription = null,
                     tint = NoorColor.accentPrimary, modifier = Modifier.padding(end = 12.dp).size(18.dp))
                Column(Modifier.weight(1f)) {
                    Text(body.title, fontSize = 16.sp, fontWeight = FontWeight.SemiBold,
                         color = NoorColor.inkPrimary)
                    Text(stringResource(R.string.usearch_go_to_ayah), fontSize = 12.sp,
                         color = NoorColor.inkSecondary)
                }
            }
            HorizontalDivider(color = NoorColor.inkPrimary.copy(alpha = 0.06f))
        }
        is SearchBody.Snippet -> {
            if (body.isQuran) {
                // Rendered exactly like the Quran tab's verse results.
                Column(
                    Modifier
                        .fillMaxWidth()
                        .clickable(onClick = onClick)
                        .padding(horizontal = 20.dp, vertical = 8.dp)
                ) {
                    Text(
                        searchSnippet(body.text, normalizedQuery),
                        fontFamily = QuranFont,
                        fontSize = 17.sp,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                        color = NoorColor.inkPrimary,
                        style = arabicText(),
                        modifier = Modifier.fillMaxWidth())
                    Text(body.reference, fontSize = 12.sp, color = NoorColor.inkSecondary,
                         modifier = Modifier.padding(top = 4.dp))
                }
                HorizontalDivider(color = NoorColor.inkPrimary.copy(alpha = 0.06f))
            } else {
                SearchHitRow(
                    text = body.text,
                    normalizedQuery = normalizedQuery,
                    reference = body.reference,
                    isArabic = body.isArabic,
                    onClick = onClick)
            }
        }
    }
}

// MARK: - Sources

private fun runSection(
    context: Context,
    section: SearchSection,
    query: String,
    surahs: List<Surah>,
    bookmarks: List<BookmarkEntry>,
    corpora: SearchCorpora,
    tafsirVersion: Int,
): SectionResult {
    val normalized = SearchText.normalizeForSearch(query)
    return when (section) {
        SearchSection.SURAHS -> {
            val items = ArrayList<SearchItem>()
            // A typed "2:255" is offered first (ASCII or Arabic-Indic digits).
            SearchText.parseReference(query)?.let { (sid, a) ->
                surahs.firstOrNull { it.id == sid && a in 1..it.ayahCount }?.let { s ->
                    items += SearchItem(
                        "ref.$sid:$a",
                        SearchBody.Reference("‏${surahLabel(s)} · ${ref(sid, a)}"),
                        SearchRoute.Quran(sid, a))
                }
            }
            val referenceSurah = SearchText.referenceSurah(query)
            val matches = if (referenceSurah != null) surahs.filter { it.id == referenceSurah }
                          else surahs.filter { SearchText.surahNameMatches(it, normalized) }
            matches.forEach { s ->
                items += SearchItem(
                    "surah.${s.id}",
                    SearchBody.Title(surahLabel(s),
                                     if (isArabicLocale()) s.nameEnglish else s.nameArabic, s.id),
                    SearchRoute.Quran(s.id, null))
            }
            SectionResult(items)
        }
        SearchSection.AYAT -> {
            if (query.length < 2) return SectionResult(emptyList())
            val found = QuranDb.get(context).searchVerses(query)
            SectionResult(
                found.hits.take(100).map { hit ->
                    val name = surahs.firstOrNull { it.id == hit.surahId }?.let(::surahLabel).orEmpty()
                    SearchItem(
                        "ayah.${hit.surahId}:${hit.ayah}",
                        SearchBody.Snippet(hit.text, "‏$name · ${ref(hit.surahId, hit.ayah)}",
                                           isArabic = true, isQuran = true),
                        SearchRoute.Quran(hit.surahId, hit.ayah))
                },
                truncated = found.truncated || found.hits.size > 100)
        }
        SearchSection.BOOKMARKS -> SectionResult(
            bookmarks
                .filter { b ->
                    val s = surahs.firstOrNull { it.id == b.surahId } ?: return@filter false
                    b.matches(query, listOf(s.nameArabic, s.nameTransliterated, s.nameEnglish))
                }
                // Notes first (what the user typed), then newest.
                .sortedWith(compareByDescending<BookmarkEntry> { it.note.isNotEmpty() }
                    .thenByDescending { it.createdAt })
                .mapNotNull { b ->
                    val s = surahs.firstOrNull { it.id == b.surahId } ?: return@mapNotNull null
                    SearchItem(
                        "bookmark.${b.key}",
                        // The reference and the user's own note — no ayah text.
                        SearchBody.Title("‏${surahLabel(s)} · ${ref(b.surahId, b.ayah)}",
                                         b.note.ifEmpty { null }, null),
                        SearchRoute.Quran(b.surahId, b.ayah))
                })
        SearchSection.HADITH -> {
            val hits = HadithLibrary.search(context, query, limit = 40)
            SectionResult(
                hits.map { hit ->
                    val reference = "${hit.collection.localizedName} · ${hit.bookTitle} · ${hit.hadith.number}"
                    SearchItem(
                        "hadith.${hit.collection.key}.${hit.hadith.book}.${hit.hadith.number}",
                        SearchBody.Snippet(hit.hadith.arabic, reference, isArabic = true, isQuran = false),
                        SearchRoute.Hadith(
                            hit.hadith.arabic,
                            "${hit.collection.localizedName} · ${hit.hadith.number} · ${hit.bookTitle}"))
                },
                truncated = hits.size >= 40)
        }
        SearchSection.ATHKAR -> {
            val found = searchAthkar(corpora.athkar, query)
            fun title(c: DhikrCategory) =
                if (isArabicLocale()) c.title else (c.titleEn ?: c.title)
            val items = ArrayList<SearchItem>()
            found.categories.forEach { c ->
                items += SearchItem("athkar.cat.${c.title}", SearchBody.Title(title(c), null, null),
                                    SearchRoute.Athkar(c.title))
            }
            found.items.take(40).forEach { hit ->
                items += SearchItem(
                    "athkar.${hit.category.title}#${hit.itemIndex}",
                    SearchBody.Snippet(hit.text, title(hit.category), isArabic = true, isQuran = false),
                    SearchRoute.Athkar(hit.category.title))
            }
            SectionResult(items)
        }
        SearchSection.LEARN -> {
            val items = ArrayList<SearchItem>()
            corpora.matns.forEach { (matn, index) ->
                index.search(query).take(20).forEach { hit ->
                    items += SearchItem(
                        "matn.${matn.id}#${hit.line.number}",
                        SearchBody.Snippet(
                            hit.text,
                            "${matn.displayTitle()} · " +
                                context.getString(R.string.learn_line_n, hit.line.number.localizedDigits()),
                            isArabic = true, isQuran = false),
                        SearchRoute.Learn(LearnStart("matn:${matn.id}", line = hit.line.number)))
                }
            }
            SectionResult(items)
        }
        SearchSection.TAFSIR -> {
            // Packs already on the device only: building the index never fetches.
            val items = ArrayList<SearchItem>()
            corpora.tafsir(tafsirVersion).forEach { index ->
                val edition = Tafsir.named(index.slug)
                val gharib = index.slug == Tafsir.GHARIB_SLUG
                val groupTitle = context.getString(
                    if (gharib) R.string.tafsir_group_gharib else R.string.tafsir_group_tafsir,
                    edition.displayName)
                index.search(query, limit = 12).forEach { hit ->
                    val name = surahs.firstOrNull { it.id == hit.surah }?.let(::surahLabel).orEmpty()
                    items += SearchItem(
                        "tafsir.${index.slug}#${hit.surah}:${hit.ayah}",
                        SearchBody.Snippet(hit.text, "$groupTitle · $name · ${ref(hit.surah, hit.ayah)}",
                                           isArabic = edition.isArabic, isQuran = false),
                        SearchRoute.Learn(LearnStart(if (gharib) "gharib" else "tafsir",
                                                     surah = hit.surah, ayah = hit.ayah)))
                }
            }
            SectionResult(items)
        }
    }
}
