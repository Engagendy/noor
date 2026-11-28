package com.engagendy.noor

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.ui.draw.clip
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/// One page of the detail pager, whatever the hadith's source.
/// `key` is its bookmark key ("bukhari:123"); null (a universal-search open,
/// which carries only text) shows no bookmark toggle.
private data class HadithPage(
    val arabic: String, val reference: String, val number: String? = null,
    val key: String? = null,
)

/// What the detail screen shows: the tapped hadith plus its neighbours,
/// swipeable like iOS's TabView page style (HadithDetailView.swift).
/// `collection`/`book` (set for Sahih-pack books) let the pager record the
/// reading place (`resume.hadith`).
private data class HadithDetail(
    val pages: List<HadithPage>, val initialIndex: Int,
    val collection: HadithCollection? = null, val book: Int = 0,
) {
    constructor(arabic: String, reference: String, key: String? = null) :
        this(listOf(HadithPage(arabic, reference, key = key)), 0)
}

/// Forty-collection title: Arabic from the bundled data, English forms
/// (as on iOS) in the en locale.
private fun fortyTitle(context: android.content.Context, key: String, arabic: String): String =
    if (isArabicLocale()) arabic
    else when (key) {
        "nawawi" -> context.getString(R.string.g2_forty_nawawi)
        "qudsi" -> context.getString(R.string.g2_forty_qudsi)
        else -> arabic
    }

@Composable
fun HadithScreen(
    modifier: Modifier = Modifier,
    /// A one-search result: open this hadith's own detail screen. The serial
    /// (bumped per tap) re-opens the same hadith on a second tap.
    openArabic: String? = null,
    openReference: String? = null,
    openSerial: Int = 0,
    onOpenConsumed: () -> Unit = {},
    /// Today's Continue card / noor://hadith/continue: open this saved
    /// place (book + hadith). Dropped silently if the pack is gone.
    resume: HadithResume? = null,
    resumeSerial: Int = 0,
    onResumeConsumed: () -> Unit = {},
) {
    val context = LocalContext.current

    var forty by remember { mutableStateOf<List<BundledHadith>>(emptyList()) }
    var query by rememberSaveable { mutableStateOf("") }
    var results by remember { mutableStateOf<List<HadithSearchHit>>(emptyList()) }

    // Drill-down state is saveable so it survives a tab switch (MainActivity's
    // per-tab SaveableStateHolder). The collection is an enum (Bundle-able),
    // the book is saved by its fields, and the detail — a whole book's hadith
    // texts, too big for a Bundle — by an in-memory token.
    var openForty by rememberSaveable { mutableStateOf<String?>(null) }
    var openSahih by rememberSaveable { mutableStateOf<HadithCollection?>(null) }
    var openBook by rememberSaveable(saver = bookStateSaver) { mutableStateOf<HadithBook?>(null) }
    var detail by rememberSaveable(saver = detailStateSaver) { mutableStateOf<HadithDetail?>(null) }
    var openBookmarks by rememberSaveable { mutableStateOf(false) }

    LaunchedEffect(Unit) {
        // Big files parse off the main thread. Pack states live in
        // HadithLibrary so an in-flight download survives leaving the tab.
        val loaded = withContext(Dispatchers.IO) {
            val items = HadithStore.load(context)
            val states = HadithCollection.entries.associateWith {
                if (HadithLibrary.isDownloaded(context, it)) PackState.READY
                else PackState.NOT_DOWNLOADED
            }
            items to states
        }
        forty = loaded.first
        // Disk is the truth except while a download is still running.
        loaded.second.forEach { (collection, state) ->
            if (HadithLibrary.packStates[collection] != PackState.DOWNLOADING) {
                HadithLibrary.packStates[collection] = state
            }
        }
    }
    LaunchedEffect(openSerial) {
        if (openArabic != null && openReference != null) {
            detail = HadithDetail(openArabic, openReference)
            onOpenConsumed()
        }
    }
    LaunchedEffect(resumeSerial) {
        val saved = resume ?: return@LaunchedEffect
        onResumeConsumed()
        val target = withContext(Dispatchers.IO) {
            val collection = HadithCollection.entries.firstOrNull { it.key == saved.collection }
                ?: return@withContext null
            if (!HadithLibrary.isDownloaded(context, collection)) return@withContext null
            val book = HadithLibrary.books(context, collection).firstOrNull { it.index == saved.book }
                ?: return@withContext null
            val list = HadithLibrary.hadiths(context, collection, book.index)
            val at = list.indexOfFirst { it.number == saved.number }
            if (at < 0) null else Triple(collection, book, bookDetail(collection, book, list, at))
        } ?: return@LaunchedEffect
        openForty = null
        openSahih = target.first
        openBook = target.second
        detail = target.third
    }
    LaunchedEffect(query) {
        delay(350)
        results = withContext(Dispatchers.IO) { HadithLibrary.search(context, query) }
    }

    // System back pops one level of the drill-down, mirroring each header's
    // back button: detail → book → collection books → collections root.
    androidx.activity.compose.BackHandler(
        enabled = detail != null || openBook != null || openSahih != null || openForty != null ||
            openBookmarks
    ) {
        when {
            detail != null -> detail = null
            openBook != null -> openBook = null
            openSahih != null -> openSahih = null
            openForty != null -> openForty = null
            else -> openBookmarks = false
        }
    }

    val currentDetail = detail
    if (currentDetail != null) {
        HadithDetailScreen(currentDetail, onBack = { detail = null }, modifier = modifier)
        return
    }
    val sahih = openSahih
    val book = openBook
    if (openBookmarks && sahih == null && openForty == null) {
        HadithBookmarksScreen(forty, onBack = { openBookmarks = false },
                              openDetail = { detail = it }, modifier = modifier)
        return
    }
    if (sahih != null && book != null) {
        BookHadithsScreen(sahih, book, onBack = { openBook = null },
                          openDetail = { detail = it }, modifier = modifier)
        return
    }
    if (sahih != null) {
        SahihBooksScreen(sahih, onBack = { openSahih = null },
                         openBook = { openBook = it }, modifier = modifier)
        return
    }
    val fortyKey = openForty
    if (fortyKey != null) {
        val items = forty.filter { it.collection == fortyKey }.sortedBy { it.number }
        FortyListScreen(items, onBack = { openForty = null },
                        openDetail = { detail = it }, modifier = modifier)
        return
    }

    // nawawi before qudsi, like iOS.
    val fortyGroups = forty.groupBy { it.collection }
        .entries.sortedByDescending { it.key }

    LazyColumn(modifier.fillMaxSize()) {
        item {
            Text(stringResource(R.string.g2_hadith_title), fontSize = 28.sp, fontWeight = FontWeight.Bold,
                 color = NoorColor.inkPrimary,
                 modifier = Modifier.padding(horizontal = 20.dp, vertical = 12.dp))
        }
        item {
            HadithSearchField(query, onChange = { query = it })
        }
        if (query.isNotBlank()) {
            if (results.isEmpty()) {
                item {
                    Text(stringResource(R.string.g2_no_results_download), fontSize = 14.sp,
                         color = NoorColor.inkSecondary,
                         modifier = Modifier.padding(horizontal = 20.dp, vertical = 14.dp))
                }
            }
            items(results) { hit ->
                Column(
                    Modifier
                        .fillMaxWidth()
                        .clickable {
                            detail = HadithDetail(
                                hit.hadith.arabic,
                                "${hit.collection.localizedName} · ${hit.hadith.number} · ${hit.bookTitle}",
                                HadithBookmarks.key(hit.collection.key, hit.hadith.number))
                        }
                        .padding(horizontal = 20.dp, vertical = 10.dp)
                ) {
                    Text(hit.hadith.arabic, fontSize = 15.sp, maxLines = 2,
                         color = NoorColor.inkPrimary, style = arabicText(),
                         modifier = Modifier.fillMaxWidth())
                    Text("${hit.collection.localizedName} · ${hit.bookTitle} · ${hit.hadith.number}",
                         fontSize = 12.sp, color = NoorColor.accentGold,
                         modifier = Modifier.padding(top = 3.dp))
                }
                HorizontalDivider(color = NoorColor.inkPrimary.copy(alpha = 0.06f))
            }
        } else {
            if (HadithBookmarks.keys.isNotEmpty()) {
                item {
                    val count = HadithBookmarks.keys.size.localizedDigits()
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(min = 48.dp)
                            .clickable { openBookmarks = true }
                            .padding(horizontal = 20.dp, vertical = 10.dp)
                    ) {
                        Icon(painterResource(R.drawable.ic_bookmark_fill), contentDescription = null,
                             tint = NoorColor.accentGold, modifier = Modifier.size(20.dp))
                        Text(stringResource(R.string.hb_title), fontSize = 16.sp,
                             fontWeight = FontWeight.SemiBold, color = NoorColor.inkPrimary,
                             modifier = Modifier.weight(1f).padding(horizontal = 12.dp))
                        Text(count, fontSize = 12.sp, color = NoorColor.inkSecondary)
                    }
                    HorizontalDivider(color = NoorColor.inkPrimary.copy(alpha = 0.06f))
                }
            }
            item { HadithSectionHeader(stringResource(R.string.g2_sahihain)) }
            items(HadithCollection.entries) { collection ->
                val state = HadithLibrary.packStates[collection] ?: PackState.NOT_DOWNLOADED
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween,
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 20.dp, vertical = 6.dp)
                        .clip(RoundedCornerShape(14.dp))
                        .background(NoorColor.bgElevated, RoundedCornerShape(14.dp))
                        .clickable(enabled = state == PackState.READY) { openSahih = collection }
                        .padding(horizontal = 18.dp, vertical = 16.dp)
                ) {
                    Column {
                        Text(collection.localizedName, fontSize = 16.sp,
                             fontWeight = FontWeight.SemiBold, color = NoorColor.inkPrimary)
                        if (state != PackState.READY) {
                            Text(stringResource(R.string.g2_size_mb, collection.sizeMb.localizedDigits()),
                                 fontSize = 12.sp,
                                 color = NoorColor.inkSecondary,
                                 modifier = Modifier.padding(top = 2.dp))
                        }
                    }
                    when (state) {
                        // Disclosure points in the forward direction: LEFT in
                        // Arabic, RIGHT in English.
                        PackState.READY -> Icon(
                            painterResource(NoorIcons.chevronForward()),
                            contentDescription = null,
                            tint = NoorColor.accentPrimary,
                            modifier = Modifier.size(16.dp))
                        PackState.DOWNLOADING -> CircularProgressIndicator(
                            color = NoorColor.accentPrimary, strokeWidth = 2.dp,
                            modifier = Modifier.size(22.dp))
                        PackState.NOT_DOWNLOADED, PackState.FAILED -> Text(
                            stringResource(
                                if (state == PackState.FAILED) R.string.g2_retry
                                else R.string.g2_download),
                            fontSize = 14.sp, fontWeight = FontWeight.SemiBold,
                            color = NoorColor.accentPrimary,
                            modifier = Modifier
                                .clickable { HadithLibrary.startDownload(context, collection) }
                                .padding(8.dp))
                    }
                }
            }
            item { HadithSectionHeader(stringResource(R.string.g2_forty_section)) }
            items(fortyGroups) { group ->
                Row(
                    horizontalArrangement = Arrangement.SpaceBetween,
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable { openForty = group.key }
                        .padding(horizontal = 20.dp, vertical = 14.dp)
                ) {
                    Column {
                        Text(fortyTitle(context, group.key, group.value[0].collectionArabic),
                             fontSize = 16.sp,
                             fontWeight = FontWeight.SemiBold, color = NoorColor.inkPrimary)
                        Text(stringResource(R.string.g2_hadith_count, group.value.size.localizedDigits()),
                             fontSize = 12.sp,
                             color = NoorColor.inkSecondary,
                             modifier = Modifier.padding(top = 2.dp))
                    }
                    // Disclosure points forward: LEFT in Arabic, RIGHT in English.
                    Icon(painterResource(NoorIcons.chevronForward()),
                         contentDescription = null,
                         tint = NoorColor.accentPrimary,
                         modifier = Modifier.size(16.dp))
                }
                HorizontalDivider(color = NoorColor.inkPrimary.copy(alpha = 0.06f))
            }
        }
    }
}

@Composable
private fun HadithSectionHeader(title: String) {
    Text(title, fontSize = 14.sp, fontWeight = FontWeight.SemiBold,
         color = NoorColor.accentPrimary,
         modifier = Modifier.padding(horizontal = 20.dp, vertical = 10.dp))
}

@Composable
private fun HadithSearchField(query: String, onChange: (String) -> Unit,
                              placeholder: String = stringResource(R.string.g2_search_all_hadith)) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 20.dp, vertical = 4.dp)
            .background(NoorColor.bgElevated, RoundedCornerShape(12.dp))
            // 48dp tall so the clear button can carry a full touch target
            // without the field growing when a query is typed.
            .heightIn(min = 48.dp)
            .padding(horizontal = 14.dp, vertical = 2.dp)
    ) {
        BasicTextField(
            value = query,
            onValueChange = onChange,
            singleLine = true,
            textStyle = TextStyle(fontSize = 15.sp, color = NoorColor.inkPrimary,
                                  fontFamily = NoorFont.family),
            cursorBrush = SolidColor(NoorColor.accentPrimary),
            modifier = Modifier.fillMaxWidth(if (query.isEmpty()) 1f else 0.88f),
            decorationBox = { inner ->
                if (query.isEmpty()) {
                    Text(placeholder, fontSize = 15.sp, color = NoorColor.inkSecondary)
                }
                inner()
            }
        )
        if (query.isNotEmpty()) {
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .size(44.dp)
                    .clip(CircleShape)
                    .clickable { onChange("") }
            ) {
                Icon(painterResource(R.drawable.ic_close),
                     contentDescription = stringResource(R.string.g2_clear_search),
                     tint = NoorColor.inkSecondary, modifier = Modifier.size(15.dp))
            }
        }
    }
}

@Composable
private fun HadithHeaderBar(title: String, onBack: () -> Unit) {
    Row(
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp)
    ) {
        Text(title, fontSize = 18.sp, fontWeight = FontWeight.Bold,
             color = NoorColor.inkPrimary, modifier = Modifier.fillMaxWidth(0.8f))
        Text(stringResource(R.string.g2_back), color = NoorColor.accentPrimary, fontWeight = FontWeight.SemiBold,
             modifier = Modifier.clickable(onClick = onBack).padding(8.dp))
    }
}

/// One Forty collection: numbered rows → detail.
@Composable
private fun FortyListScreen(items: List<BundledHadith>, onBack: () -> Unit,
                            openDetail: (HadithDetail) -> Unit, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val title = items.firstOrNull()
        ?.let { fortyTitle(context, it.collection, it.collectionArabic) } ?: ""
    Column(modifier.fillMaxSize()) {
        HadithHeaderBar(title, onBack)
        LazyColumn(Modifier.fillMaxSize()) {
            items(items) { hadith ->
                // Arabic row: number chip on the right, text reads RTL —
                // in the English UI too.
                ArabicDirection { Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable {
                            // Whole collection is swipeable from the tapped hadith, like iOS.
                            openDetail(HadithDetail(
                                pages = items.map {
                                    HadithPage(
                                        it.arabic,
                                        fortyTitle(context, it.collection, it.collectionArabic) +
                                            " · " + context.getString(
                                                R.string.g2_hadith_n, it.number.localizedDigits()),
                                        key = HadithBookmarks.key(it.collection, it.number.toString()))
                                },
                                initialIndex = items.indexOf(hadith).coerceAtLeast(0)))
                        }
                        .padding(horizontal = 20.dp, vertical = 10.dp)
                ) {
                    Text(hadith.number.localizedDigits(), fontSize = 13.sp,
                         fontWeight = FontWeight.SemiBold, color = NoorColor.accentGold,
                         modifier = Modifier.padding(end = 12.dp))
                    Text(hadith.arabic, fontSize = 15.sp, maxLines = 2,
                         color = NoorColor.inkPrimary, style = arabicText(),
                         modifier = Modifier.weight(1f))
                } }
                HorizontalDivider(color = NoorColor.inkPrimary.copy(alpha = 0.06f))
            }
        }
    }
}

/// The books (كتب) of one Sahih, searchable by title.
@Composable
private fun SahihBooksScreen(collection: HadithCollection, onBack: () -> Unit,
                             openBook: (HadithBook) -> Unit, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    var books by remember { mutableStateOf<List<HadithBook>>(emptyList()) }
    var query by rememberSaveable { mutableStateOf("") }
    LaunchedEffect(collection) {
        books = withContext(Dispatchers.IO) { HadithLibrary.books(context, collection) }
    }
    val filtered = if (query.isBlank()) books
        else books.filter { it.arabicTitle.contains(query.trim()) }

    Column(modifier.fillMaxSize()) {
        HadithHeaderBar(collection.localizedName, onBack)
        HadithSearchField(query, onChange = { query = it }, placeholder = stringResource(R.string.g2_search_books))
        LazyColumn(Modifier.fillMaxSize()) {
            items(filtered) { book ->
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable { openBook(book) }
                        .padding(horizontal = 20.dp, vertical = 10.dp)
                ) {
                    Text(book.index.localizedDigits(), fontSize = 13.sp,
                         fontWeight = FontWeight.Bold, color = NoorColor.accentGold,
                         modifier = Modifier.padding(end = 12.dp))
                    Column {
                        Text(book.arabicTitle, fontSize = 15.sp, style = arabicText(),
                             fontWeight = FontWeight.SemiBold, color = NoorColor.inkPrimary)
                        Text(stringResource(R.string.g2_hadith_count, book.count.localizedDigits()),
                             fontSize = 12.sp,
                             color = NoorColor.inkSecondary)
                    }
                }
                HorizontalDivider(color = NoorColor.inkPrimary.copy(alpha = 0.06f))
            }
        }
    }
}

/// The detail pager over a whole book (iOS pages over the full book list).
private fun bookDetail(collection: HadithCollection, book: HadithBook,
                       list: List<LibraryHadith>, at: Int) = HadithDetail(
    pages = list.map {
        HadithPage(it.arabic, "${collection.localizedName} · ${it.number} · ${book.arabicTitle}", it.number,
                   HadithBookmarks.key(collection.key, it.number))
    },
    initialIndex = at.coerceAtLeast(0), collection = collection, book = book.index)

/// The hadiths of one book, searchable within.
@Composable
private fun BookHadithsScreen(collection: HadithCollection, book: HadithBook, onBack: () -> Unit,
                              openDetail: (HadithDetail) -> Unit, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    var hadithList by remember { mutableStateOf<List<LibraryHadith>>(emptyList()) }
    var query by rememberSaveable { mutableStateOf("") }
    // The saved place, when it is in THIS book and still resolves.
    var resumeOffer by remember { mutableStateOf<LibraryHadith?>(null) }
    LaunchedEffect(collection, book.index) {
        val loaded = withContext(Dispatchers.IO) {
            val list = HadithLibrary.hadiths(context, collection, book.index)
            val saved = HadithResume.load(KhatmahPlan.prefs(context))
            list to saved
        }
        hadithList = loaded.first
        val saved = loaded.second
        if (saved != null && saved.collection == collection.key && saved.book == book.index) {
            resumeOffer = hadithList.firstOrNull { it.number == saved.number }
        }
    }
    val trimmed = query.trim()
    val filtered = if (trimmed.isEmpty()) hadithList
        else hadithList.filter { it.arabic.contains(trimmed) || it.number == trimmed }

    Column(modifier.fillMaxSize()) {
        HadithHeaderBar(book.arabicTitle, onBack)
        HadithSearchField(query, onChange = { query = it }, placeholder = stringResource(R.string.g2_search_hadiths))
        resumeOffer?.let { target ->
            ResumeBanner(
                detail = stringResource(R.string.g1_hadith_n,
                                        target.number.toIntOrNull()?.localizedDigits() ?: target.number),
                onContinue = {
                    resumeOffer = null
                    openDetail(bookDetail(collection, book, hadithList,
                                          hadithList.indexOf(target)))
                },
                onDismiss = { resumeOffer = null })
        }
        LazyColumn(Modifier.fillMaxSize()) {
            items(filtered) { hadith ->
                ArabicDirection { Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable {
                            // iOS pages over the full book list even when tapped
                            // from a filtered search within the book.
                            resumeOffer = null
                            openDetail(bookDetail(collection, book, hadithList,
                                                  hadithList.indexOf(hadith)))
                        }
                        .padding(horizontal = 20.dp, vertical = 10.dp)
                ) {
                    Text(hadith.number, fontSize = 12.sp, fontWeight = FontWeight.SemiBold,
                         color = NoorColor.accentGold,
                         modifier = Modifier.padding(end = 12.dp))
                    Text(hadith.arabic, fontSize = 15.sp, maxLines = 3,
                         color = NoorColor.inkPrimary, style = arabicText(),
                         modifier = Modifier.weight(1f))
                } }
                HorizontalDivider(color = NoorColor.inkPrimary.copy(alpha = 0.06f))
            }
        }
    }
}

/// Full hadith text + gold reference + share-as-image.
/// Swiping pages to the previous/next hadith in the same list, like iOS's
/// TabView(.page) in HadithDetailView.swift / LibraryHadithDetail. Under the
/// app's forced RTL the pager already advances in reading direction.
@Composable
private fun HadithDetailScreen(detail: HadithDetail, onBack: () -> Unit,
                               modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val pagerState = rememberPagerState(initialPage = detail.initialIndex) { detail.pages.size }
    // Record the hadith on screen as the reading place once its page settles
    // (a flow collector, never composition).
    val collection = detail.collection
    if (collection != null) {
        LaunchedEffect(detail) {
            snapshotFlow { pagerState.settledPage }.collect { i ->
                val number = detail.pages.getOrNull(i)?.number ?: return@collect
                withContext(Dispatchers.IO) {
                    HadithResume.save(KhatmahPlan.prefs(context), collection, detail.book, number)
                }
            }
        }
    }
    Column(modifier.fillMaxSize()) {
        Row(
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp)
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.g2_share), color = NoorColor.accentPrimary, fontWeight = FontWeight.SemiBold,
                 modifier = Modifier
                     .clickable {
                         // Share the page currently in view, not the tapped one.
                         val page = detail.pages[pagerState.currentPage]
                         scope.launch {
                             val bitmap = withContext(Dispatchers.IO) {
                                 ShareCard.render(context, page.arabic, page.reference)
                             }
                             ShareCard.share(context, bitmap, text = page.reference)
                         }
                     }
                     .padding(8.dp))
            // The page in view, like iOS's toolbar toggle (gold, filled when saved).
            val pageKey = detail.pages.getOrNull(pagerState.currentPage)?.key
            if (pageKey != null) {
                val saved = pageKey in HadithBookmarks.keys
                Box(
                    contentAlignment = Alignment.Center,
                    modifier = Modifier
                        .size(48.dp)
                        .clip(CircleShape)
                        .clickable { HadithBookmarks.toggle(context, pageKey) }
                        .semantics {
                            contentDescription = context.getString(R.string.hb_bookmark)
                            selected = saved
                        }
                ) {
                    Icon(painterResource(if (saved) R.drawable.ic_bookmark_fill else R.drawable.ic_bookmark),
                         contentDescription = null, tint = NoorColor.accentGold,
                         modifier = Modifier.size(22.dp))
                }
            }
            }
            Text(stringResource(R.string.g2_back), color = NoorColor.accentPrimary, fontWeight = FontWeight.SemiBold,
                 modifier = Modifier.clickable(onClick = onBack).padding(8.dp))
        }
        HorizontalPager(state = pagerState, modifier = Modifier.fillMaxSize()) { i ->
            val page = detail.pages[i]
            Column(
                Modifier
                    .fillMaxSize()
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 20.dp)
            ) {
                // The hadith's own words in bold, its chain and attribution
                // regular; `<br>` tags of the bundled text become line breaks.
                Text(remember(page.arabic) { MatnEmphasis.annotated(page.arabic) },
                     fontSize = 18.sp, lineHeight = 34.sp,
                     color = NoorColor.inkPrimary, style = arabicText(),
                     modifier = Modifier.fillMaxWidth())
                Text(page.reference, fontSize = 13.sp, fontWeight = FontWeight.SemiBold,
                     color = NoorColor.accentGold, style = arabicText(),
                     modifier = Modifier.fillMaxWidth().padding(top = 16.dp, bottom = 24.dp))
            }
        }
    }
}

/// All bookmarked hadiths (iOS HadithBookmarksView): the Forty (bundled) and
/// any downloaded Sahih, sorted by key. A key whose pack is not downloaded
/// is skipped, exactly as on iOS. Rows open the single hadith; the trailing
/// button removes it.
@Composable
private fun HadithBookmarksScreen(forty: List<BundledHadith>, onBack: () -> Unit,
                                  openDetail: (HadithDetail) -> Unit, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    class Entry(val key: String, val title: String, val arabic: String, val detail: HadithDetail)
    var resolved by remember { mutableStateOf<List<Entry>?>(null) }
    LaunchedEffect(Unit) {
        val snapshot = HadithBookmarks.keys.sorted()
        resolved = withContext(Dispatchers.IO) {
            val arabicUI = isArabicLocale()
            buildList {
                for (key in snapshot) {
                    val colon = key.indexOf(':')
                    if (colon <= 0) continue
                    val source = key.substring(0, colon)
                    val number = key.substring(colon + 1)
                    val pack = HadithCollection.entries.firstOrNull { it.key == source }
                    if (pack != null) {
                        if (!HadithLibrary.isDownloaded(context, pack)) continue
                        val found = HadithLibrary.lookup(context, pack, number) ?: continue
                        val bookTitle = if (arabicUI) found.bookAr else found.bookEn
                        add(Entry(key,
                            "${pack.localizedName} · $bookTitle · $number", found.hadith.arabic,
                            HadithDetail(found.hadith.arabic,
                                "${pack.localizedName} · $number · $bookTitle", key)))
                    } else {
                        val item = forty.firstOrNull { it.collection == source && it.number.toString() == number }
                            ?: continue
                        val name = fortyTitle(context, item.collection, item.collectionArabic)
                        add(Entry(key, "$name · $number", item.arabic,
                            HadithDetail(item.arabic,
                                name + " · " + context.getString(
                                    R.string.g2_hadith_n, item.number.localizedDigits()), key)))
                    }
                }
            }
        }
    }
    Column(modifier.fillMaxSize()) {
        HadithHeaderBar(stringResource(R.string.hb_title), onBack)
        val list = resolved
        if (list == null) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                CircularProgressIndicator(color = NoorColor.accentPrimary, strokeWidth = 2.dp,
                                          modifier = Modifier.size(28.dp))
            }
            return@Column
        }
        // Removed rows vanish at once (the live key set filters the snapshot).
        val shown = list.filter { it.key in HadithBookmarks.keys }
        if (shown.isEmpty()) {
            Text(stringResource(R.string.hb_none), fontSize = 14.sp, color = NoorColor.inkSecondary,
                 modifier = Modifier.padding(horizontal = 20.dp, vertical = 14.dp))
        }
        LazyColumn(Modifier.fillMaxSize()) {
            items(shown, key = { it.key }) { entry ->
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(
                        Modifier
                            .weight(1f)
                            .clickable { openDetail(entry.detail) }
                            .padding(start = 20.dp, top = 10.dp, bottom = 10.dp)
                    ) {
                        Text(entry.arabic, fontSize = 15.sp, maxLines = 2,
                             color = NoorColor.inkPrimary, style = arabicText(),
                             modifier = Modifier.fillMaxWidth())
                        Text(entry.title, fontSize = 12.sp, color = NoorColor.accentGold,
                             modifier = Modifier.padding(top = 3.dp))
                    }
                    val remove = stringResource(R.string.hb_remove)
                    Box(
                        contentAlignment = Alignment.Center,
                        modifier = Modifier
                            .size(48.dp)
                            .clip(CircleShape)
                            .clickable { HadithBookmarks.toggle(context, entry.key) }
                    ) {
                        Icon(painterResource(R.drawable.ic_bookmark_fill), contentDescription = remove,
                             tint = NoorColor.accentGold, modifier = Modifier.size(20.dp))
                    }
                }
                HorizontalDivider(color = NoorColor.inkPrimary.copy(alpha = 0.06f))
            }
        }
    }
}

/// A `HadithBook?` state saved as [index, title, count] (empty = null).
private val bookStateSaver =
    androidx.compose.runtime.saveable.Saver<
        androidx.compose.runtime.MutableState<HadithBook?>, ArrayList<Any>>(
        save = { s -> s.value?.let { arrayListOf<Any>(it.index, it.arabicTitle, it.count) } ?: arrayListOf() },
        restore = { a ->
            mutableStateOf(
                if (a.size == 3) HadithBook(a[0] as Int, a[1] as String, a[2] as Int) else null)
        })

/// Open hadith details, by token, for the life of the process. A detail can
/// carry every hadith of a book (the pager swipes the whole list), far too
/// much for the saved-state Bundle — so only the token is saved. After a
/// process death the token resolves to nothing and the reader lands on the
/// (restored) list it came from.
private object HadithDetailTokens {
    private val details = HashMap<String, HadithDetail>()
    fun put(detail: HadithDetail): String =
        java.util.UUID.randomUUID().toString().also {
            // One open detail per screen; keep the map from growing.
            if (details.size > 8) details.clear()
            details[it] = detail
        }
    fun get(token: String): HadithDetail? = details[token]
}

private val detailStateSaver =
    androidx.compose.runtime.saveable.Saver<
        androidx.compose.runtime.MutableState<HadithDetail?>, String>(
        save = { s -> s.value?.let { HadithDetailTokens.put(it) } ?: "" },
        restore = { token -> mutableStateOf(HadithDetailTokens.get(token)) })
