package com.engagendy.noor

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.ui.draw.clip
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInParent
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.isTraversalGroup
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.text
import androidx.compose.ui.semantics.traversalIndex
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.util.Date
import java.util.Locale
import kotlin.math.min
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/// One page's measurement: the mapped words and their widths per line
/// index, and the single scale the whole page renders at (the smallest any
/// line needs, so one glyph size serves the page like the print).
private data class PageMeasure(
    val words: Map<Int, List<String>>,
    val widths: Map<Int, List<Float>>,
    val scale: Float,
    /// Baseline of a printed word as a share of its measured height — where
    /// the word-meaning hint hangs from.
    val baselineRatio: Float = 0.62f,
)

/// Pixel-faithful Madani mushaf: HorizontalPager over all 604 printed
/// pages, with the iOS reader chrome — a fixed-height top strip that
/// cross-fades between full controls (back · surah + juz/page · play · Aa)
/// and the minimal reading line; a tap on the page toggles it.
///
/// `onSwitchMode(mode, surahId, ayah)`: مصحف or آية آية picked in the "Aa"
/// options panel — the caller persists `reader.mode` and reopens the
/// flow/ayah reader at the current page's first surah/ayah.
@Composable
fun MushafScreen(
    startPage: Int,
    onBack: () -> Unit,
    /// Ayah arrived at (search / juz / bookmark, or a surah's first ayah when
    /// opened from the index) — softly highlighted until playback starts,
    /// like the iOS reader's selectedKey.
    selectAyah: AyahRef? = null,
    onSwitchMode: (mode: String, surahId: Int, ayah: Int) -> Unit,
    /// Opens the reader at another ayah (similar-ayat sheet's "Go to ayah").
    onOpenReference: ((surahId: Int, ayah: Int) -> Unit)? = null,
    modifier: Modifier = Modifier,
) {
    val context = LocalContext.current
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    // "Share as video" state — screen level, so it outlives the actions sheet.
    val videoShare = rememberShareVideoShare(scope)
    val pager = rememberPagerState(
        initialPage = (startPage - 1).coerceIn(0, PageLayoutDb.PAGE_COUNT - 1)
    ) { PageLayoutDb.PAGE_COUNT }
    // Chrome visibility lives in the shared `ReaderChrome`, not in a local
    // copy: the bottom tab bar follows this exact state (iOS parity), and a
    // mirror could disagree with the strip. Reads and writes below are
    // unchanged — `by` delegates straight to the shared MutableState.
    var chromeVisible by ReaderChrome.chromeState
    // This reader hides its chrome, so its tab bar floats over the page
    // instead of insetting it (see ReaderChrome / MainActivity).
    androidx.compose.runtime.DisposableEffect(Unit) {
        ReaderChrome.chromeHides = true
        onDispose { ReaderChrome.chromeHides = false }
    }
    var showOptions by remember { mutableStateOf(false) }
    var showGoToPage by remember { mutableStateOf(false) }
    // Surah drawer (same component as the flow reader) — it replaced the
    // chrome's back button, so it also carries the way out of the reader.
    var showSurahList by remember { mutableStateOf(false) }
    val allSurahs by produceState(emptyList<Surah>()) {
        value = withContext(Dispatchers.IO) { QuranDb.get(context).surahs() }
    }
    // The options panel and the drawer are plain overlays (not dialogs):
    // back closes them first; with them closed, the caller's handler pops
    // the mushaf itself. (GoToPageDialog is a real Dialog and consumes back
    // on its own.)
    androidx.activity.compose.BackHandler(enabled = showOptions) { showOptions = false }
    androidx.activity.compose.BackHandler(enabled = showSurahList) { showSurahList = false }
    // Ayat on the long-pressed line — the iOS ayah-actions sheet (a picker
    // first when the line carries more than one).
    var actionRefs by remember { mutableStateOf<List<AyahRef>>(emptyList()) }
    // Highlighted when nothing is being recited (recitation wins).
    // Saveable: back on the Quran tab, a highlight cleared by playback must
    // not come back.
    var selected by androidx.compose.runtime.saveable.rememberSaveable(
        selectAyah, saver = ayahRefStateSaver) { mutableStateOf(selectAyah) }
    // Tafsir opened from that sheet (survives the sheet's self-dismiss).
    var tafsirRef by remember { mutableStateOf<AyahRef?>(null) }
    var similarRef by remember { mutableStateOf<AyahRef?>(null) }
    // The one word-meaning card (غريب القرآن): a floating overlay, so the
    // rigid page underneath never resizes. Swiping to another page closes it.
    var wordCard by remember { mutableStateOf<WordCard?>(null) }
    LaunchedEffect(Unit) { WordMeanings.init(context) }
    LaunchedEffect(pager) { snapshotFlow { pager.currentPage }.drop(1).collect { wordCard = null } }
    val arabicUi = isArabicUi()
    /// A glossed word was tapped: show its meaning; in a non-Arabic interface
    /// add the word's bundled English gloss once it has been read off-main.
    /// [position] is the word NUMBER in the ayah text (not the printed
    /// group — see PageLayoutDb.dbWords).
    fun showWord(card: WordCard, position: Int) {
        wordCard = card
        if (arabicUi) return
        scope.launch {
            val gloss = withContext(Dispatchers.IO) {
                runCatching {
                    PageLayoutDb.get(context).translationForDbWord(card.surahId, card.ayah, position)
                }.getOrNull()
            }
            if (gloss != null && wordCard == card) wordCard = card.copy(gloss = gloss)
        }
    }

    // Follow-along page flip (iOS onChange(of: recitingKey)): while the
    // player recites, the pager tracks the playing ayah's printed page —
    // unless the reader manually swiped away since playback started.
    // Saveable (with the last recitation key acted on): leaving the Quran
    // tab disposes this screen, and the follow effect below restarts on
    // return. Its first emission is the CURRENT recitation — unchanged — and
    // must not flip the restored page back to it (onChange semantics).
    var followPlayback by androidx.compose.runtime.saveable.rememberSaveable { mutableStateOf(true) }
    var followTargetPage by androidx.compose.runtime.saveable.rememberSaveable { mutableStateOf(0) }
    var followSeenKey by androidx.compose.runtime.saveable.rememberSaveable { mutableStateOf(-1) }

    // Direct prefs writes off the composition (khatmah frontier, streak);
    // nothing observes these as Compose state.
    LaunchedEffect(pager) {
        snapshotFlow { pager.settledPage }.collect { index ->
            // A settle on a page other than the recitation target means the
            // user swiped away — stop auto-flipping until playback restarts.
            if (NoorPlayer.currentSurah != 0 && followTargetPage > 0 &&
                index + 1 != followTargetPage
            ) {
                followPlayback = false
            }
            withContext(Dispatchers.IO) { ReadingProgress.pageViewed(context, index + 1) }
        }
    }
    // Recompose-driven (snapshotFlow over the player's Compose state — no
    // polling): resolve the playing ayah's page off-main, then animate.
    LaunchedEffect(pager) {
        var wasPlaying = false
        snapshotFlow { NoorPlayer.currentSurah to NoorPlayer.currentAyah }
            .collect { (surahId, ayah) ->
                val playing = surahId != 0 && ayah != 0
                // Same recitation as before the tab switch: nothing changed.
                val key = surahId * 1000 + ayah
                if (key == followSeenKey) { wasPlaying = playing; return@collect }
                followSeenKey = key
                // A new recitation replaces the arrival highlight (iOS
                // startPlayback clears selectedKey).
                if (playing && !wasPlaying) selected = null
                wasPlaying = playing
                if (surahId == 0 || ayah == 0) {
                    // Playback stopped — the next session follows again.
                    followTargetPage = 0
                    followPlayback = true
                    return@collect
                }
                val page = withContext(Dispatchers.IO) {
                    runCatching { PageLayoutDb.get(context).pageFor(surahId, ayah) }
                        .getOrDefault(0)
                }
                if (page !in 1..PageLayoutDb.PAGE_COUNT) return@collect
                followTargetPage = page
                if (followPlayback && page != pager.currentPage + 1) {
                    pager.animateScrollToPage(page - 1)
                }
            }
    }
    // The reader swiped away, then drove the player by hand (previous / next /
    // play, or tapped the pill's ayah reference): treat that as "follow the
    // recitation again" and jump straight back to the ayah being recited.
    LaunchedEffect(pager) {
        snapshotFlow { NoorPlayer.resyncRequest }
            .drop(1)
            .collect {
                val surahId = NoorPlayer.currentSurah
                val ayah = NoorPlayer.currentAyah
                if (surahId == 0 || ayah == 0) return@collect
                followPlayback = true
                selected = AyahRef(surahId, ayah)
                val page = withContext(Dispatchers.IO) {
                    runCatching { PageLayoutDb.get(context).pageFor(surahId, ayah) }
                        .getOrDefault(0)
                }
                if (page !in 1..PageLayoutDb.PAGE_COUNT) return@collect
                followTargetPage = page
                if (page != pager.currentPage + 1) pager.animateScrollToPage(page - 1)
            }
    }
    // Auto-hide the chrome shortly after arrival, like the iOS reader.
    LaunchedEffect(Unit) {
        delay(2500)
        chromeVisible = false
    }

    val currentPage = pager.currentPage + 1
    // Top-of-page surah for the title — a tiny indexed lookup, off-main.
    val titleSurah by produceState<Surah?>(initialValue = null, currentPage) {
        value = withContext(Dispatchers.IO) {
            val surahId = PageLayoutDb.get(context).firstSurahOnPage(currentPage)
            QuranDb.get(context).surahs().firstOrNull { it.id == surahId }
        }
    }

    // مصحف / آية آية picked from the panel: resolve the current page's first
    // surah/ayah off-main, then hand off — the caller persists `reader.mode`
    // and swaps this screen for the flow/ayah reader.
    fun pickMode(newMode: String) {
        showOptions = false
        if (newMode == "page") return  // Already here — just close the panel.
        val page = pager.currentPage + 1
        scope.launch {
            val start = withContext(Dispatchers.IO) {
                PageLayoutDb.get(context).firstAyahOnPage(page)
            } ?: return@launch
            onSwitchMode(newMode, start.surahId, start.ayah)
        }
    }

    Box(modifier.fillMaxSize()) {
    Column(Modifier.fillMaxSize()) {
        MushafTopBar(
            page = currentPage,
            surah = titleSurah,
            chromeVisible = chromeVisible,
            optionsOpen = showOptions,
            onToggleChrome = { chromeVisible = !chromeVisible },
            onToggleOptions = { showOptions = !showOptions },
            onGoToPage = { showGoToPage = true },
            onOpenList = {
                showOptions = false
                chromeVisible = true
                showSurahList = true
            })
        Box(Modifier.weight(1f)) {
            HorizontalPager(state = pager, modifier = Modifier.fillMaxSize(), beyondViewportPageCount = 1) { index ->
                MadaniPage(
                    page = index + 1,
                    selected = selected,
                    onJumpToMarker = {
                        ReadingMarkers.current?.page?.let { target ->
                            scope.launch {
                                if (kotlin.math.abs(target - 1 - pager.currentPage) <= 2) {
                                    pager.animateScrollToPage(target - 1)
                                } else {
                                    pager.scrollToPage(target - 1)
                                }
                            }
                        }
                    },
                    // A plain tap closes an open word card first; otherwise it
                    // toggles the chrome exactly as before.
                    onTap = { if (wordCard != null) wordCard = null else chromeVisible = !chromeVisible },
                    activeCard = wordCard,
                    onWord = ::showWord,
                    onAyahLongPress = { refs -> actionRefs = refs })
            }
            if (showOptions) {
                // Scrim: any tap outside the panel dismisses it (flow-reader parity).
                Box(
                    Modifier
                        .fillMaxSize()
                        .pointerInput(Unit) { detectTapGestures { showOptions = false } }
                )
                // Shared panel. In "page" mode it shows only the reading-mode
                // picker and the audio download: the printed Madani page has
                // fixed QCF geometry on a rigid 15-row grid, so a translation
                // line, a word gloss, a hifz blur and the text-size stepper
                // have nowhere to land (iOS parity — those toggles used to
                // appear here and silently threw the reader into ayah mode).
                ReaderOptionsPanel(
                    mode = "page",
                    fontSize = 26f,
                    onMode = ::pickMode,
                    onFontSize = {},
                    downloadSurah = titleSurah,
                    wordMeanings = WordMeanings.enabled,
                    onWordMeanings = { on ->
                        WordMeanings.setEnabled(context, on)
                        if (!on) wordCard = null
                    },
                    modifier = Modifier.align(Alignment.TopCenter)
                )
            }
        }
    }
    wordCard?.let { card ->
        WordMeaningCard(
            card = card,
            onTafsir = { tafsirRef = AyahRef(card.surahId, card.ayah) },
            onClose = { wordCard = null },
            modifier = Modifier.align(Alignment.BottomCenter),
            onStep = { showWord(it, it.words.first) })
    }
    SurahDrawer(
        visible = showSurahList,
        surahs = allSurahs,
        currentSurahId = titleSurah?.id ?: 1,
        onPick = { picked ->
            showSurahList = false
            selected = AyahRef(picked.id, 1)
            scope.launch {
                val page = withContext(Dispatchers.IO) {
                    runCatching { PageLayoutDb.get(context).firstPage(picked.id) }.getOrDefault(0)
                }
                if (page in 1..PageLayoutDb.PAGE_COUNT) pager.animateScrollToPage(page - 1)
            }
        },
        onClose = { showSurahList = false },
        onExitReader = { showSurahList = false; onBack() })
    }
    // Long-pressed ayah → the same actions sheet as the flow reader
    // (play from here, tafsir, share, copy, bookmark). Verse text and surah
    // info resolve off-main from the verified DB.
    val bookmarkDialogs = rememberBookmarkDialogs()
    if (actionRefs.isNotEmpty()) {
        MushafAyahActions(
            actionRefs,
            // The sheet dismisses itself before firing the action, so tafsir
            // state must outlive it — it lives here on the screen.
            onOpenTafsir = { ref -> tafsirRef = ref },
            onOpenSimilar = { ref -> similarRef = ref },
            onShareVideo = { verse, surah, count -> videoShare.start(verse, surah, count) },
            onEditNote = { bookmarkDialogs.noteFor = it },
            onAddToFolder = { bookmarkDialogs.folderFor = it },
            onDismiss = { actionRefs = emptyList() })
    }
    // Note / folder dialogs live on the screen, above the self-dismissing sheet.
    BookmarkDialogsHost(bookmarkDialogs)
    ShareVideoProgressDialog(videoShare)
    tafsirRef?.let { ref -> MushafTafsir(ref, onDismiss = { tafsirRef = null }) }
    similarRef?.let { ref ->
        SimilarAyatSheet(ref.surahId, ref.ayah, onGoToAyah = onOpenReference,
                         onDismiss = { similarRef = null })
    }
    // Go-to-page (iOS GoToPageSheet): opened from the juz/page line in the
    // top bar; animates the pager like the iOS withAnimation currentPage set.
    if (showGoToPage) {
        GoToPageDialog(
            onGo = { page ->
                scope.launch { pager.animateScrollToPage(page - 1) }
            },
            onDismiss = { showGoToPage = false })
    }
}

/// Outlives the actions sheet: the sheet dismisses itself before firing
/// its action, so work launched from callbacks must not die with it.
private val ayahActionScope = kotlinx.coroutines.CoroutineScope(
    kotlinx.coroutines.SupervisorJob() + kotlinx.coroutines.Dispatchers.Main)

/// Ayah actions from a Madani-page long-press — resolves the verse and
/// surah off-main, then shows the shared AyahActionsSheet + TafsirSheet.
@Composable
private fun MushafAyahActions(
    refs: List<AyahRef>,
    onOpenTafsir: (AyahRef) -> Unit,
    onOpenSimilar: (AyahRef) -> Unit,
    onShareVideo: (Verse, Surah, Int) -> Unit,
    /// Hoisted to the screen: the sheet dismisses itself before firing.
    onEditNote: (AyahRef) -> Unit,
    onAddToFolder: (AyahRef) -> Unit,
    onDismiss: () -> Unit,
) {
    // One ayah → its actions directly; several → pick one first (iOS
    // AyahActionsSheet.versePicker).
    var picked by remember(refs) { mutableStateOf(refs.singleOrNull()) }
    val ref = picked
    if (ref == null) {
        MushafAyahPicker(refs, onPick = { picked = it }, onDismiss = onDismiss)
        return
    }
    val context = LocalContext.current
    val scope = ayahActionScope
    val loaded by produceState<Pair<Verse, Surah>?>(initialValue = null, ref) {
        value = withContext(Dispatchers.IO) {
            val surah = QuranDb.get(context).surahs().firstOrNull { it.id == ref.surahId }
                ?: return@withContext null
            val verse = QuranDb.get(context).verses(ref.surahId)
                .firstOrNull { it.ayah == ref.ayah } ?: return@withContext null
            verse to surah
        }
    }
    val (verse, surah) = loaded ?: return
    AyahActionsSheet(
        verse = verse,
        isBookmarked = BookmarkStore.data.entry(surah.id, verse.ayah) != null,
        mark = BookmarkStore.data.entry(surah.id, verse.ayah),
        onHighlight = { BookmarkStore.setHighlight(context, surah.id, verse.ayah, it) },
        onEditNote = { onEditNote(AyahRef(surah.id, verse.ayah)) },
        onAddToFolder = { onAddToFolder(AyahRef(surah.id, verse.ayah)) },
        onPlay = {
            scope.launch {
                val pageEnd = withContext(Dispatchers.IO) {
                    runCatching {
                        PageLayoutDb.get(context).pageEndAyah(surah.id, verse.ayah)
                    }.getOrDefault(0)
                }
                NoorPlayer.play(surah.id, surah.ayahCount, verse.ayah, surah.nameArabic, pageEnd)
            }
        },
        onTafsir = { onOpenTafsir(ref) },
        onSimilar = { onOpenSimilar(ref) },
        availableAyat = AyahShareRun.available(surah, verse.ayah),
        onShare = { count ->
            scope.launch {
                val bitmap = withContext(Dispatchers.IO) {
                    val run = AyahShareRun.verses(context, surah.id, verse.ayah, count)
                        .ifEmpty { listOf(verse) }
                    ShareCard.render(
                        context,
                        AyahShareRun.cardText(run),
                        AyahShareRun.reference(context, surah, run),
                        useQuranFont = true)
                }
                ShareCard.share(context, bitmap)
            }
        },
        onShareVideo = { count -> onShareVideo(verse, surah, count) },
        onCopy = { count ->
            scope.launch {
                val run = withContext(Dispatchers.IO) {
                    AyahShareRun.verses(context, surah.id, verse.ayah, count)
                }.ifEmpty { listOf(verse) }
                val clipboard = context.getSystemService(android.content.Context.CLIPBOARD_SERVICE)
                    as android.content.ClipboardManager
                clipboard.setPrimaryClip(android.content.ClipData.newPlainText(
                    context.getString(R.string.g2_ayah_clip_label),
                    AyahShareRun.clipText(surah, run)))
            }
        },
        onToggleBookmark = { BookmarkStore.toggle(context, surah.id, verse.ayah) },
        onDismiss = onDismiss,
        markerHere = ReadingMarkers.current?.key == surah.id * 1000 + verse.ayah,
        onPlaceMarker = { ReadingMarkers.placeAt(context, scope, surah.id, verse.ayah) },
        onRemoveMarker = { ReadingMarkers.set(context, null) })
}

/// The pressed line carries several ayat: list them (number + opening
/// words, from the verified DB) and hand the chosen one to the actions.
@OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
@Composable
private fun MushafAyahPicker(
    refs: List<AyahRef>,
    onPick: (AyahRef) -> Unit,
    onDismiss: () -> Unit,
) {
    val context = LocalContext.current
    val verses by produceState(emptyList<Verse>(), refs) {
        value = withContext(Dispatchers.IO) {
            val db = QuranDb.get(context)
            refs.mapNotNull { ref ->
                db.verses(ref.surahId).firstOrNull { it.ayah == ref.ayah }
            }
        }
    }
    androidx.compose.material3.ModalBottomSheet(
        onDismissRequest = onDismiss, containerColor = NoorColor.bgPrimary
    ) {
      // Own window — re-apply the in-app language (see AyahActionsSheet).
      NoorLocaleProvider {
        Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp).padding(bottom = 32.dp)) {
            verses.forEach { verse ->
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(10.dp))
                        .clickable { onPick(AyahRef(verse.surahId, verse.ayah)) }
                        .padding(vertical = 10.dp, horizontal = 4.dp)
                ) {
                    Box(
                        contentAlignment = Alignment.Center,
                        modifier = Modifier
                            .size(30.dp)
                            .background(NoorColor.accentGold.copy(alpha = 0.18f), CircleShape)
                    ) {
                        Text(
                            verse.ayah.localizedDigits(),
                            fontSize = 12.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = NoorColor.inkPrimary)
                    }
                    Spacer(Modifier.width(12.dp))
                    Text(
                        verse.text,
                        fontFamily = QuranFont,
                        fontSize = 18.sp,
                        maxLines = 1,
                        overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis,
                        color = NoorColor.inkPrimary,
                        style = arabicText(),
                        modifier = Modifier.weight(1f))
                    Spacer(Modifier.width(8.dp))
                    Icon(
                        painterResource(NoorIcons.chevronForward()),
                        contentDescription = null,
                        tint = NoorColor.inkSecondary,
                        modifier = Modifier.size(14.dp))
                }
            }
        }
      }
    }
}

/// Tafsir for a page ayah — its own loader so it survives the actions
/// sheet dismissing itself before the action fires.
@Composable
private fun MushafTafsir(ref: AyahRef, onDismiss: () -> Unit) {
    val context = LocalContext.current
    val loaded by produceState<Pair<Verse, Surah>?>(initialValue = null, ref) {
        value = withContext(Dispatchers.IO) {
            val surah = QuranDb.get(context).surahs().firstOrNull { it.id == ref.surahId }
                ?: return@withContext null
            val verse = QuranDb.get(context).verses(ref.surahId)
                .firstOrNull { it.ayah == ref.ayah } ?: return@withContext null
            verse to surah
        }
    }
    val (verse, surah) = loaded ?: return
    TafsirSheet(
        surahId = surah.id,
        ayah = verse.ayah,
        ayahText = verse.text,
        onDismiss = onDismiss,
        surahName = surah.nameArabic)
}

/// Fixed-height strip, iOS SurahReaderView.topBar parity: full controls
/// (circular elevated back, surah name over «الجزء · صفحة», play/pause, Aa)
/// cross-faded with the minimal line (surah · time · juz/page).
@Composable
private fun MushafTopBar(
    page: Int,
    surah: Surah?,
    chromeVisible: Boolean,
    optionsOpen: Boolean,
    onToggleChrome: () -> Unit,
    onToggleOptions: () -> Unit,
    onGoToPage: () -> Unit,
    onOpenList: () -> Unit,
) {
    val context = LocalContext.current
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    val juz = PageLayoutDb.juzForPage(page)
    val juzLine = stringResource(
        R.string.g2_juz_page_line, juz.localizedDigits(), page.localizedDigits())
    val fullAlpha by animateFloatAsState(if (chromeVisible) 1f else 0f, label = "chrome")

    fun playFromPage() {
        if (NoorPlayer.currentSurah != 0) {
            NoorPlayer.toggle()
            return
        }
        scope.launch {
            val start = withContext(Dispatchers.IO) {
                PageLayoutDb.get(context).firstAyahOnPage(page)
            } ?: return@launch
            val info = withContext(Dispatchers.IO) {
                QuranDb.get(context).surahs().firstOrNull { it.id == start.surahId }
            } ?: return@launch
            NoorPlayer.play(info.id, info.ayahCount, start.ayah, info.nameArabic)
        }
    }

    Box(
        Modifier
            .fillMaxWidth()
            .height(50.dp)
            .background(NoorColor.bgPrimary.copy(alpha = 0.92f))
            .clickable(onClick = onToggleChrome)
            .padding(horizontal = 14.dp)
    ) {
        // Full chrome row.
        Row(
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier.fillMaxSize().alpha(fullAlpha)
        ) {
            // Circular elevated surah-list button, 48dp touch target: opens
            // the surah drawer (which also holds the exit back to the Quran
            // tab). Only live while the chrome is showing.
            // While the chrome is hidden the whole strip is a "show chrome"
            // target, exactly as the old back button behaved (it was
            // disabled, so taps fell through to the strip).
            SurahListButton(size = 48) {
                if (chromeVisible) onOpenList() else onToggleChrome()
            }
            Spacer(Modifier.weight(1f))
            // Center title opens go-to-page while the chrome is visible
            // (iOS: the juz/page line under the title is the button).
            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                modifier = Modifier.clickable(
                    enabled = chromeVisible,
                    onClickLabel = stringResource(R.string.g2_go_to_page),
                    onClick = onGoToPage)
            ) {
                Text(
                    surah?.nameArabic ?: "",
                    fontFamily = HafsFont,
                    fontSize = 17.sp,
                    color = NoorColor.inkPrimary,
                    maxLines = 1)
                Text(juzLine, fontSize = 11.sp, color = NoorColor.inkSecondary)
            }
            Spacer(Modifier.weight(1f))
            // Play/pause reflecting the live player state — tinted vectors
            // (SF play.fill / pause.fill), never emoji glyphs.
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .size(48.dp)
                    .clip(CircleShape)
                    .clickable(enabled = chromeVisible) { playFromPage() }
            ) {
                Icon(
                    painterResource(
                        if (NoorPlayer.currentSurah != 0 && NoorPlayer.isPlaying)
                            R.drawable.ic_pause_fill else R.drawable.ic_play_fill),
                    contentDescription = stringResource(
                        if (NoorPlayer.currentSurah != 0 && NoorPlayer.isPlaying)
                            R.string.g2_pause else R.string.g2_play),
                    tint = NoorColor.accentPrimary,
                    modifier = Modifier.size(17.dp))
            }
            // "Aa" toggles the shared reader-options panel (iOS readerMenu):
            // gold tint while open, accent otherwise.
            val readerOptions = stringResource(R.string.feat_a11y_reader_options)
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .size(48.dp)
                    .clip(CircleShape)
                    .clickable(enabled = chromeVisible, onClick = onToggleOptions)
                    .clearAndSetSemantics {
                        contentDescription = readerOptions
                        if (chromeVisible) onClick { onToggleOptions(); true }
                        selected = optionsOpen
                    }
            ) {
                Text(
                    "Aa",
                    fontSize = 17.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = if (optionsOpen) NoorColor.accentGold else NoorColor.accentPrimary,
                    textAlign = TextAlign.Center)
            }
        }
        // Minimal reading row: surah · time · juz/page.
        if (!chromeVisible) {
            // Live clock: ticks on the minute boundary and uses the device
            // 12/24-hour preference + locale digits (never a hard-coded "h:mm").
            val timeFormat = remember(context) {
                android.text.format.DateFormat.getTimeFormat(context)
            }
            val time by produceState("", timeFormat) {
                while (true) {
                    val now = System.currentTimeMillis()
                    value = timeFormat.format(Date(now))
                    delay(60_000L - now % 60_000L)
                }
            }
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier.fillMaxSize().alpha(1f - fullAlpha)
            ) {
                Text(surah?.nameArabic ?: "", fontFamily = HafsFont, fontSize = 15.sp,
                     color = NoorColor.inkSecondary, maxLines = 1)
                Spacer(Modifier.weight(1f))
                Text(time, fontSize = 12.sp, color = NoorColor.inkSecondary)
                Spacer(Modifier.weight(1f))
                Text(juzLine, fontSize = 12.sp, color = NoorColor.inkSecondary)
            }
        }
    }
}

private class PageContent(
    val lines: List<PageLine>,
    val fontFamily: FontFamily?,
    val basmala: String?,
    /// TalkBack layer: the QCF glyphs are private-use codepoints, not
    /// readable text, so each ayah on the page gets its own node carrying
    /// the verified DB text (iOS MadaniPageView does the same).
    val ayahs: List<PageAyah> = emptyList(),
    /// Display name per surah whose header is printed on this page.
    val headerNames: Map<Int, String> = emptyMap(),
)

/// One ayah of a Madani page as TalkBack reads it: the reference, the
/// UNTOUCHED DB text (only the reader's leading-basmala slice applied, as on
/// screen), and the printed rows it spans.
private class PageAyah(
    val ref: AyahRef,
    val surahName: String,
    val text: String,
    val firstRow: Int,
    val lastRow: Int,
)

/// Ayat of a page in reading order with their row spans — runs off-main.
private fun pageAyahs(db: QuranDb, lines: List<PageLine>, surahs: Map<Int, Surah>): List<PageAyah> {
    val rows = LinkedHashMap<AyahRef, IntArray>()
    lines.forEachIndexed { i, line ->
        if (line.kind != LineKind.Words) return@forEachIndexed
        line.ayahRefs.forEach { ref -> rows.getOrPut(ref) { intArrayOf(i, i) }[1] = i }
    }
    if (rows.isEmpty()) return emptyList()
    val verses = rows.keys.map { it.surahId }.distinct()
        .associateWith { id -> db.verses(id).associateBy { it.ayah } }
    return rows.map { (ref, span) ->
        val verse = verses[ref.surahId]?.get(ref.ayah)
        PageAyah(
            ref = ref,
            surahName = surahs[ref.surahId]?.displayName() ?: ref.surahId.toString(),
            text = verse?.let { db.textWithoutLeadingBasmala(it) } ?: "",
            firstRow = span[0],
            lastRow = span[1])
    }
}

/// Quiet automatic re-download attempts before the page settles on the
/// tap-to-retry placeholder.
private const val AUTO_RETRIES = 3

/// What the placeholder should say. "Downloading" (spinner) and
/// "unavailable" (failed — tap to retry) used to look identical, which is
/// most of why the reader seemed to say "not available" so often.
private enum class PagePhase { LOADING, DOWNLOADING, UNAVAILABLE, READY }

@Composable
private fun MadaniPage(
    page: Int,
    selected: AyahRef?,
    onJumpToMarker: () -> Unit,
    onTap: () -> Unit,
    activeCard: WordCard? = null,
    onWord: (WordCard, Int) -> Unit = { _, _ -> },
    onAyahLongPress: (List<AyahRef>) -> Unit = {},
) {
    val context = LocalContext.current
    // `attempt` counts the quiet automatic retries inside one cycle; a tap
    // on Retry (or a worker delivering the file) starts a new `cycle`.
    var attempt by remember(page) { mutableStateOf(0) }
    var cycle by remember(page) { mutableStateOf(0) }
    var phase by remember(page) { mutableStateOf(PagePhase.LOADING) }
    // Layout rows + the ~600 KB page font parse off the main thread.
    val content by produceState<PageContent?>(initialValue = null, page, cycle, attempt) {
        // Spinner on the first load only — during an auto-retry the
        // placeholder stays put instead of flashing back to a spinner.
        if (attempt == 0) value = null
        val onDisk = withContext(Dispatchers.IO) { PageFontStore.isCached(context, page) }
        phase = if (onDisk) PagePhase.LOADING else PagePhase.DOWNLOADING
        value = withContext(Dispatchers.IO) {
            val lines = PageLayoutDb.get(context).lines(page)
            val db = QuranDb.get(context)
            val surahs = db.surahs().associateBy { it.id }
            PageContent(
                lines = lines,
                fontFamily = PageFontStore.ensure(context, page),
                basmala = db.basmala(),
                ayahs = pageAyahs(db, lines, surahs),
                headerNames = lines.mapNotNull { line ->
                    when (val kind = line.kind) {
                        is LineKind.SurahHeader -> kind.surahId
                        is LineKind.SurahHeaderWithBasmala -> kind.surahId
                        else -> null
                    }
                }.associateWith { id -> surahs[id]?.displayName() ?: id.toString() })
        }
        // Prefetch ahead for smooth swiping and follow-along page flips.
        launch(Dispatchers.IO) {
            PageFontStore.ensure(context, page + 1)
            PageFontStore.ensure(context, page + 2)
            PageFontStore.ensure(context, page - 1)
        }
    }
    // A transient network hiccup must not strand the page on the offline
    // placeholder: keep retrying quietly every few seconds while visible.
    // Keyed on the PageContent instance: every produceState run yields a new
    // object, so the effect restarts after each failed attempt (a boolean key
    // would stay `true` from the initial null through the failure and never
    // re-fire).
    val loaded = content
    LaunchedEffect(loaded) {
        if (loaded == null) return@LaunchedEffect
        if (loaded.fontFamily != null) { phase = PagePhase.READY; return@LaunchedEffect }
        // No network at all: say so at once rather than spin through the
        // retries into the void. Otherwise bounded with backoff (3s, 6s,
        // 12s) so a genuinely broken link does not re-download forever; the
        // tap-to-retry below stays available without a limit.
        val online = withContext(Dispatchers.IO) { PageFontStore.isOnline(context) }
        if (online && attempt < AUTO_RETRIES) {
            phase = PagePhase.DOWNLOADING
            delay(3000L shl attempt)
            attempt++
        } else {
            phase = PagePhase.UNAVAILABLE
        }
    }
    // The background worker (or a neighbour prefetch) may land this page's
    // file while the placeholder is up — reload the moment it does.
    val landed = PageFontStore.landedGeneration
    LaunchedEffect(landed, phase) {
        if (phase == PagePhase.UNAVAILABLE &&
            withContext(Dispatchers.IO) { PageFontStore.isCached(context, page) }) {
            attempt = 0; cycle++
        }
    }

    when {
        loaded != null && loaded.fontFamily != null ->
            MadaniPageBody(loaded, page, selected, onJumpToMarker, { attempt = 0; cycle++ }, onTap, activeCard, onWord, onAyahLongPress)
        phase == PagePhase.UNAVAILABLE -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                Text(
                    stringResource(R.string.g2_page_font_unavailable),
                    fontSize = 15.sp,
                    textAlign = TextAlign.Center,
                    color = NoorColor.inkSecondary,
                    modifier = Modifier.padding(horizontal = 30.dp)
                )
                Text(
                    stringResource(R.string.g2_retry),
                    fontSize = 15.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = NoorColor.accentPrimary,
                    modifier = Modifier
                        .padding(top = 14.dp)
                        .clip(RoundedCornerShape(10.dp))
                        .background(NoorColor.stateReciting, RoundedCornerShape(10.dp))
                        .clickable { attempt = 0; cycle++ }
                        .padding(horizontal = 18.dp, vertical = 10.dp)
                )
            }
        }
        else -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                CircularProgressIndicator(color = NoorColor.accentPrimary)
                if (phase == PagePhase.DOWNLOADING) {
                    Text(
                        stringResource(R.string.g2_page_downloading),
                        fontSize = 14.sp,
                        color = NoorColor.inkSecondary,
                        modifier = Modifier.padding(top = 14.dp)
                    )
                }
            }
        }
    }
}

@Composable
private fun MadaniPageBody(
    content: PageContent,
    page: Int,
    selected: AyahRef?,
    onJumpToMarker: () -> Unit,
    /// The page font turned out to be unusable — refetch and re-render.
    onFontUnusable: () -> Unit,
    onTap: () -> Unit,
    activeCard: WordCard? = null,
    onWord: (WordCard, Int) -> Unit = { _, _ -> },
    onAyahLongPress: (List<AyahRef>) -> Unit = {},
) {
    val context = LocalContext.current
    // Word meanings (غريب القرآن): load the page's surahs cache-first, then
    // resolve which printed words carry a meaning. `glossed` re-derives when
    // a surah lands (WordMeanings.version) or the switch flips.
    val meaningsOn = WordMeanings.enabled
    val meaningsVersion = WordMeanings.version
    LaunchedEffect(content.lines, meaningsOn) {
        if (!meaningsOn) return@LaunchedEffect
        content.ayahs.map { it.ref.surahId }.distinct().forEach { WordMeanings.ensure(context, it) }
    }
    val bodies = remember(content.ayahs) { content.ayahs.associate { it.ref to it.text } }
    // Printed position → word number(s): a few ayat print two words as one
    // group. The table is scanned once off-main; identity until it lands.
    val layoutDb = remember { PageLayoutDb.get(context) }
    var mergedReady by remember { mutableStateOf(false) }
    LaunchedEffect(meaningsOn) {
        if (!meaningsOn || mergedReady) return@LaunchedEffect
        withContext(Dispatchers.IO) { runCatching { layoutDb.warmMergedWords() } }
        mergedReady = true
    }
    /// The card for group [index] of printed line [line] (with the word
    /// number it was found at), or null.
    fun cardAt(line: PageLine, index: Int): Pair<WordCard, Int>? {
        val ref = line.wordRefs.getOrNull(index)?.takeIf { it.isWord } ?: return null
        val body = bodies[AyahRef(ref.surahId, ref.ayah)] ?: return null
        for (word in layoutDb.dbWords(ref.surahId, ref.ayah, ref.position)) {
            wordCardFor(ref.surahId, ref.ayah, body, word)?.let { return it to word }
        }
        return null
    }
    // line index → indices of its glossed words.
    val glossed = remember(content.lines, bodies, meaningsOn, meaningsVersion, mergedReady) {
        if (!meaningsOn) emptyMap()
        else content.lines.mapIndexedNotNull { lineIndex, line ->
            val hits = line.wordRefs.indices.filter { cardAt(line, it) != null }.toSet()
            if (hits.isEmpty()) null else lineIndex to hits
        }.toMap()
    }
    // Where each word of each line landed, for the tap: written by the
    // per-word layout below, read only inside the gesture.
    val wordBounds = remember(content.lines) { HashMap<Long, ClosedFloatingPointRange<Float>>() }
    val currentGlossed by androidx.compose.runtime.rememberUpdatedState(glossed)
    val currentOnTap by androidx.compose.runtime.rememberUpdatedState(onTap)
    val currentOnWord by androidx.compose.runtime.rememberUpdatedState(onWord)
    // Ayah being recited (iOS MadaniPageView highlightKey/isHighlighted):
    // reading the player's Compose state here recomposes just this page.
    val reciting =
        if (NoorPlayer.currentSurah != 0) AyahRef(NoorPlayer.currentSurah, NoorPlayer.currentAyah)
        else null
    // Recitation wins while playing; the arrival selection shows otherwise
    // (iOS highlightKey: recitingKey ?? selectedKey).
    val highlight = reciting ?: selected
    // Bookmark highlights (observable; re-tints the page when edited).
    val markData = BookmarkStore.data
    // Page height for the marker ribbon's row geometry.
    var pageHeight by remember { mutableStateOf(0f) }
    Box(Modifier.fillMaxSize().onSizeChanged { pageHeight = it.height.toFloat() }) {
    androidx.compose.foundation.layout.BoxWithConstraints(
        Modifier
            .fillMaxSize()
            .pointerInput(content.lines) {
                detectTapGestures(
                    onTap = { pos ->
                        // Only a word that carries a meaning intercepts the
                        // tap; everything else is the plain page tap.
                        var handled = false
                        val hits = currentGlossed
                        if (hits.isNotEmpty() && content.lines.isNotEmpty()) {
                            val rowPx = size.height.toFloat() / maxOf(content.lines.size, 15)
                            val top = (size.height - rowPx * content.lines.size) / 2f
                            val row = kotlin.math.floor((pos.y - top) / rowPx).toInt()
                            hits[row]?.forEach { index ->
                                val bounds = wordBounds[row * 1000L + index]
                                if (!handled && bounds != null && pos.x in bounds) {
                                    cardAt(content.lines[row], index)?.let { (card, position) ->
                                        currentOnWord(card, position)
                                        handled = true
                                    }
                                }
                            }
                        }
                        if (!handled) currentOnTap()
                    },
                    onLongPress = { pos ->
                        // Rows are a fixed height/15 tall and the block is
                        // vertically centered (iOS MadaniPageView), so the
                        // pressed row is pure geometry off that top offset;
                        // every ayah on it goes to the sheet, which asks
                        // which one when there are several (iOS parity).
                        if (content.lines.isNotEmpty()) {
                            val rowPx =
                                size.height.toFloat() / maxOf(content.lines.size, 15)
                            val top = (size.height - rowPx * content.lines.size) / 2f
                            val row = ((pos.y - top) / rowPx)
                                .toInt().coerceIn(0, content.lines.lastIndex)
                            content.lines[row].ayahRefs.distinct()
                                .takeIf { it.isNotEmpty() }
                                ?.let(onAyahLongPress)
                        }
                    })
            }
            // Same side margin as iOS (MadaniPageView.pageMargin): the
            // constraints below are measured after it, so justified lines
            // stop at the margin rather than the screen edge.
            .padding(horizontal = 16.dp)
    ) {
        // Every printed line must fit: 15 fixed rows bound the base size by
        // height AND width, then each line is measured and scaled down so
        // nothing ever clips horizontally (the iOS minimumScaleFactor).
        val density = LocalDensity.current
        val measurer = rememberTextMeasurer()
        val maxWidthPx = with(density) { maxWidth.toPx() }
        val rowHeight = maxHeight / maxOf(content.lines.size, 15)
        val baseSizePx = with(density) {
            min(maxWidthPx / 9.8f, rowHeight.toPx() * 0.72f)
        }
        val basmalaSize = with(density) { (rowHeight.toPx() * 0.45f).toSp() }
        // ONE glyph size for the whole page, like the print: every Words
        // line is measured up front and the page takes the SMALLEST scale
        // any line needs. Scaling per line made a surah's short closing
        // line (which never overflows, so it kept scale 1) render visibly
        // larger than the full-width lines around it — in the mushaf
        // justification comes from the space between words, never from
        // resizing glyphs. Cached per page + available width, so this never
        // runs on the recomposition hot path.
        val measured = remember(page, content.lines, content.fontFamily, baseSizePx, maxWidthPx) {
            val style = TextStyle(
                fontFamily = content.fontFamily,
                fontSize = with(density) { baseSizePx.toSp() })
            val target = maxWidthPx * 0.995f
            // A font file that Typeface accepted can still be rejected by
            // Compose's resolver, and an uncaught "Could not load font" here
            // kills the app on every attempt to open the page. Measure
            // defensively and treat a failure as "this font is unusable".
            runCatching {
                var pageScale = 1f
                var baselineRatio = 0f
                val words = HashMap<Int, List<String>>()
                val widths = HashMap<Int, List<Float>>()
                content.lines.forEachIndexed { index, line ->
                    if (line.kind != LineKind.Words) return@forEachIndexed
                    // Codepoints remapped to match the page font.
                    val lineWords = line.wordsV2.map { PageFontStore.mapGlyphs(it) }
                    val lineWidths = lineWords.map { word ->
                        val result = measurer.measure(
                            AnnotatedString(word), style,
                            softWrap = false, maxLines = 1)
                        if (baselineRatio == 0f && result.size.height > 0) {
                            baselineRatio = result.firstBaseline / result.size.height
                        }
                        result.size.width.toFloat()
                    }
                    words[index] = lineWords
                    widths[index] = lineWidths
                    val total = lineWidths.sum()
                    if (total > target) pageScale = min(pageScale, target / total)
                }
                PageMeasure(words, widths, pageScale,
                            if (baselineRatio > 0f) baselineRatio else 0.62f)
            }.onFailure {
                android.util.Log.e("NoorFont",
                    "measure failed page=$page family=${content.fontFamily}", it)
            }.getOrNull()
        }
        // Short pages (1, 2) keep printed row height and sit centered
        // rather than stretching a handful of lines over the whole screen.
        Column(
            // The printed glyphs are not readable text: TalkBack reads the
            // per-ayah layer below instead.
            modifier = Modifier.fillMaxSize().clearAndSetSemantics {},
            verticalArrangement = androidx.compose.foundation.layout.Arrangement.Center
        ) {
            content.lines.forEachIndexed { lineIndex, line ->
                // Soft rounded stateReciting wash behind every line that
                // carries the playing (or arrived-at) ayah — line-level, like
                // iOS page mode.
                val highlighted = highlight != null && highlight in line.ayahRefs
                // The user's bookmark highlight rides the SAME per-line wash
                // (the playback / arrival wash wins). Line-granular, like
                // the playback wash: a line holding two ayat takes the first
                // highlighted one's colour. Glyphs and layout are untouched.
                val userTint = if (highlighted) null else line.ayahRefs.firstNotNullOfOrNull { ref ->
                    markData.entry(ref.surahId, ref.ayah)?.highlight
                        ?.let { NoorColor.highlight(it) }
                }
                Box(
                    contentAlignment = Alignment.Center,
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(rowHeight)
                        .then(
                            if (highlighted)
                                Modifier.background(
                                    NoorColor.stateReciting, RoundedCornerShape(6.dp))
                            else if (userTint != null)
                                Modifier.background(userTint, RoundedCornerShape(6.dp))
                            else Modifier
                        )
                ) {
                    when (line.kind) {
                        is LineKind.SurahHeader ->
                            // A calm gold rule marks the surah boundary
                            // (name lives in the top bar, like iOS).
                            Box(
                                Modifier
                                    .fillMaxWidth()
                                    .height(0.7.dp)
                                    .background(NoorColor.accentGold.copy(alpha = 0.35f))
                            )
                        is LineKind.SurahHeaderWithBasmala, LineKind.Basmala ->
                            Text(
                                content.basmala ?: "",
                                fontFamily = QuranFont,
                                fontSize = basmalaSize,
                                maxLines = 1,
                                color = NoorColor.inkPrimary
                            )
                        LineKind.Words -> {
                            // Each word is its own Text laid out by us:
                            // negative glyph bearings can never overlap
                            // neighbors, and the slack distributes evenly
                            // like the justified Madani print. RTL: first
                            // word starts at the right edge.
                            if (measured == null) {
                                // Throw the bad file away and ask for it again;
                                // the placeholder shows until it arrives.
                                LaunchedEffect(page) {
                                    withContext(Dispatchers.IO) {
                                        PageFontStore.invalidate(context, page)
                                    }
                                    onFontUnusable()
                                }
                                return@Box
                            }
                            val words = measured.words[lineIndex] ?: return@Box
                            val widths = measured.widths[lineIndex] ?: return@Box
                            val scale = measured.scale
                            // The page's uniform size decides the printed
                            // width; justification then distributes the
                            // remaining slack between the words. Closing
                            // lines under 55% of the width stay centered,
                            // like the print.
                            val total = widths.sum() * scale
                            val target = maxWidthPx * 0.995f
                            val justify = total >= maxWidthPx * 0.55f
                            val slack = (target - total).coerceAtLeast(0f)
                            val gap = if (justify && words.size > 1)
                                slack / (words.size - 1) else 0f
                            // Words arrive in reading order, so the first must
                            // sit at the RIGHT edge whatever the interface
                            // language: under an English (LTR) UI the Row would
                            // otherwise lay them out backwards.
                            androidx.compose.runtime.CompositionLocalProvider(
                                androidx.compose.ui.platform.LocalLayoutDirection provides
                                    androidx.compose.ui.unit.LayoutDirection.Rtl
                            ) {
                            androidx.compose.foundation.layout.Row(
                                horizontalArrangement = androidx.compose.foundation.layout.Arrangement.Center,
                                verticalAlignment = Alignment.CenterVertically,
                                modifier = Modifier.fillMaxWidth()
                            ) {
                                val lineHits = glossed[lineIndex]
                                val fontPx = baseSizePx * scale
                                words.forEachIndexed { index, word ->
                                    if (index > 0 && gap > 0f) {
                                        Spacer(Modifier.width(with(density) { gap.toDp() }))
                                    }
                                    val ref = line.wordRefs.getOrNull(index)
                                    val hinted = lineHits != null && index in lineHits
                                    val active = activeCard != null && ref != null && ref.isWord &&
                                        ref.surahId == activeCard.surahId &&
                                        ref.ayah == activeCard.ayah &&
                                        layoutDb.dbWords(ref.surahId, ref.ayah, ref.position)
                                            .any { it in activeCard.words }
                                    Text(
                                        word,
                                        // Decoration only (and the tap bounds):
                                        // the glyphs themselves are untouched.
                                        modifier = if (!hinted && !active) Modifier else Modifier
                                            .onGloballyPositioned {
                                                val x = it.positionInParent().x +
                                                    with(density) { 16.dp.toPx() }
                                                wordBounds[lineIndex * 1000L + index] =
                                                    (x - gap / 2f)..(x + it.size.width + gap / 2f)
                                            }
                                            .drawBehind {
                                                val baseline = size.height * measured.baselineRatio
                                                val box = androidx.compose.ui.geometry.Rect(
                                                    0f, baseline, size.width, baseline)
                                                if (active) drawWordWash(box, fontPx * 0.8f)
                                                if (hinted) drawWordHint(box, fontPx * 0.8f)
                                            },
                                        fontFamily = content.fontFamily,
                                        fontSize = with(density) { (baseSizePx * scale).toSp() },
                                        maxLines = 1,
                                        softWrap = false,
                                        // QCF glyphs overhang their advance (the final
                                        // letter of الرحمن on page 1); Clip would cut
                                        // that ink off at the word's measured width.
                                        overflow = androidx.compose.ui.text.style.TextOverflow.Visible,
                                        color = NoorColor.inkPrimary
                                    )
                                }
                            }
                            }
                        }
                    }
                }
            }
        }
        // TalkBack layer (iOS MadaniPageView parity): one node per ayah in
        // reading order, spanning the rows it is printed on, reading
        // "Al-Baqarah · Ayah 5" then the verified DB text in Arabic. Double
        // tap opens that ayah's actions. No pointer input here — touches go
        // straight through to the page's tap/long-press handling.
        val a11yTop = (maxHeight - rowHeight * content.lines.size) / 2
        val ayahActions = stringResource(R.string.feat_a11y_ayah_actions)
        val arabic = androidx.compose.ui.text.intl.LocaleList("ar")
        Box(Modifier.fillMaxSize().semantics { isTraversalGroup = true }) {
            content.lines.forEachIndexed { row, line ->
                val surahId = when (val kind = line.kind) {
                    is LineKind.SurahHeader -> kind.surahId
                    is LineKind.SurahHeaderWithBasmala -> kind.surahId
                    else -> null
                }
                val name = surahId?.let { content.headerNames[it] } ?: return@forEachIndexed
                Box(
                    Modifier
                        .offset(y = a11yTop + rowHeight * row)
                        .fillMaxWidth()
                        .height(rowHeight)
                        .semantics {
                            contentDescription = name
                            heading()
                            traversalIndex = row * 1000f
                        }
                )
            }
            content.ayahs.forEachIndexed { index, ayah ->
                val label = stringResource(
                    R.string.g2_ayah_ref, ayah.surahName, ayah.ref.ayah.localizedDigits())
                Box(
                    Modifier
                        .offset(y = a11yTop + rowHeight * ayah.firstRow)
                        .fillMaxWidth()
                        .height(rowHeight * (ayah.lastRow - ayah.firstRow + 1))
                        .semantics(mergeDescendants = true) {
                            text = androidx.compose.ui.text.buildAnnotatedString {
                                append(label)
                                if (ayah.text.isNotEmpty()) {
                                    append("\n")
                                    pushStyle(androidx.compose.ui.text.SpanStyle(localeList = arabic))
                                    append(ayah.text)
                                    pop()
                                }
                            }
                            if (highlight == ayah.ref) this.selected = true
                            // After its first row's surah header (if any),
                            // in reading order among ayat starting on one row.
                            traversalIndex = ayah.firstRow * 1000f + 1f + index
                            onClick(label = ayahActions) {
                                onAyahLongPress(listOf(ayah.ref)); true
                            }
                        }
                )
            }
        }
    }
    // The reading marker: one ribbon row per printed ayah line, on the same
    // centred 15-row geometry the long-press uses (iOS markerRibbon).
    val marker = ReadingMarkers.current
    val ribbonLines = remember(content.lines, pageHeight) {
        if (pageHeight <= 0f || content.lines.isEmpty()) emptyList()
        else {
            val rowPx = pageHeight / maxOf(content.lines.size, 15)
            val top = (pageHeight - rowPx * content.lines.size) / 2f
            content.lines.mapIndexedNotNull { i, line ->
                val ref = line.ayahRefs.firstOrNull()
                if (line.kind != LineKind.Words || ref == null) null
                else MarkerLine(
                    top = top + rowPx * i,
                    bottom = top + rowPx * (i + 1),
                    key = ref.surahId * 1000 + ref.ayah,
                    word = line.refStarts.firstOrNull() ?: 1,
                    tag = line.line)
            }
        }
    }
    MarkerRibbonLayer(
        lines = ribbonLines,
        markedIndex = if (marker?.page == page)
            ribbonLines.indexOfFirst { it.tag == marker.line }.takeIf { it >= 0 } else null,
        hasMarker = marker != null,
        onPlace = { line ->
            ReadingMarkers.set(context, ReadingMarker(
                page, line.tag, line.key / 1000, line.key % 1000, line.word))
        },
        onJump = onJumpToMarker)
    }
}

/// An `AyahRef?` state saved as [surahId, ayah] (empty = null).
private val ayahRefStateSaver =
    androidx.compose.runtime.saveable.Saver<
        androidx.compose.runtime.MutableState<AyahRef?>, IntArray>(
        save = { s -> s.value?.let { intArrayOf(it.surahId, it.ayah) } ?: IntArray(0) },
        restore = { a ->
            mutableStateOf(if (a.size == 2) AyahRef(a[0], a[1]) else null)
        })
