package com.engagendy.noor

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.selection.selectable
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/// Reciter picker sheet — search + flags, like the iOS reciter list.
/// "Translation audio" is a PINNED row at the very top (above the search
/// field, never scrolls away) that expands in place into its six options;
/// below it are the Hafs and Warsh reciter sections.
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ReciterPickerSheet(onDismiss: () -> Unit) {
    var query by remember { mutableStateOf("") }
    // Expand-in-place: while open it replaces the search field + reciter
    // list, so the sheet never grows a second scrolling area.
    var translationsOpen by remember { mutableStateOf(false) }
    fun matches(r: ReciterA) = query.isBlank() ||
        r.nameArabic.contains(query) || r.nameEnglish.contains(query, ignoreCase = true)
    val hafs = Reciters.hafs.filter(::matches)
    val warsh = Reciters.warsh.filter(::matches)
    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = NoorColor.bgPrimary) {
        Column(Modifier.padding(horizontal = 16.dp)) {
            Text(stringResource(R.string.g2_choose_reciter), fontSize = 17.sp, fontWeight = FontWeight.Bold,
                 color = NoorColor.inkPrimary,
                 modifier = Modifier.padding(bottom = 10.dp))
            TranslationSummaryRow(
                expanded = translationsOpen,
                onClick = { translationsOpen = !translationsOpen })
            if (translationsOpen) {
                Column(
                    Modifier
                        .heightIn(max = 480.dp)
                        .verticalScroll(rememberScrollState())
                        .padding(top = 4.dp)
                ) {
                    TranslationVoice.entries.forEach { voice ->
                        TranslationRow(voice, onSelected = { translationsOpen = false })
                    }
                    SectionFooter(stringResource(R.string.g2_translation_audio_note))
                }
            } else {
                // Whole-Quran download for the selected reciter (app-scoped
                // job: it keeps running after the sheet closes).
                WholeQuranDownloadRow(
                    NoorPlayer.reciter,
                    modifier = Modifier
                        .padding(top = 8.dp)
                        .background(NoorColor.bgElevated, RoundedCornerShape(12.dp))
                        .padding(horizontal = 12.dp))
                OutlinedTextField(
                    value = query,
                    onValueChange = { query = it },
                    placeholder = { Text(stringResource(R.string.g2_search_reciters), color = NoorColor.inkSecondary) },
                    singleLine = true,
                    shape = RoundedCornerShape(12.dp),
                    colors = OutlinedTextFieldDefaults.colors(
                        focusedBorderColor = NoorColor.accentPrimary,
                        unfocusedBorderColor = NoorColor.inkSecondary.copy(alpha = 0.3f),
                        focusedContainerColor = NoorColor.bgElevated,
                        unfocusedContainerColor = NoorColor.bgElevated,
                    ),
                    modifier = Modifier.fillMaxWidth().padding(top = 8.dp, bottom = 8.dp),
                )
                LazyColumn(Modifier.heightIn(max = 480.dp)) {
                    if (hafs.isNotEmpty() && warsh.isNotEmpty()) {
                        item(key = "hafsHeader") { SectionHeader(stringResource(R.string.g2_section_hafs)) }
                    }
                    items(hafs, key = { it.id }) { ReciterRow(it, onDismiss) }
                    if (warsh.isNotEmpty()) {
                        item(key = "warshHeader") { SectionHeader(stringResource(R.string.g2_section_warsh)) }
                        items(warsh, key = { it.id }) { ReciterRow(it, onDismiss) }
                        item(key = "warshNote") { SectionFooter(stringResource(R.string.g2_warsh_note)) }
                    }
                }
            }
        }
    }
}

/// Pinned "Translation audio" row — label + current value + disclosure.
/// Tinted with the accent while a translated reading is on, so its state
/// reads at a glance.
@Composable
private fun TranslationSummaryRow(expanded: Boolean, onClick: () -> Unit) {
    val voice = NoorPlayer.translation
    val on = voice != TranslationVoice.NONE
    val label = stringResource(R.string.g2_translation_audio)
    val value = if (on) voice.localizedName else stringResource(R.string.g1_off)
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 48.dp)
            .clip(RoundedCornerShape(12.dp))
            .clickable(onClick = onClick)
            .background(
                if (on) NoorColor.accentPrimary.copy(alpha = 0.10f) else NoorColor.bgElevated,
                RoundedCornerShape(12.dp))
            .padding(horizontal = 12.dp, vertical = 10.dp)
    ) {
        Icon(
            painterResource(R.drawable.ic_translate),
            contentDescription = null,
            tint = if (on) NoorColor.accentPrimary else NoorColor.inkSecondary,
            modifier = Modifier.size(22.dp))
        Text(label, fontSize = 15.sp, fontWeight = FontWeight.SemiBold,
             maxLines = 1, color = NoorColor.inkPrimary)
        // The value takes the slack and ellipsizes, so the label never wraps.
        Text(value, fontSize = 13.sp, maxLines = 1,
             overflow = TextOverflow.Ellipsis,
             textAlign = TextAlign.End,
             color = if (on) NoorColor.accentPrimary else NoorColor.inkSecondary,
             modifier = Modifier.weight(1f))
        Icon(
            painterResource(
                if (expanded) NoorIcons.chevronBackward() else NoorIcons.chevronForward()),
            contentDescription = null,
            tint = if (on) NoorColor.accentPrimary else NoorColor.inkSecondary,
            modifier = Modifier.size(16.dp))
    }
}

@Composable
private fun SectionHeader(title: String) {
    Text(title, fontSize = 13.sp, fontWeight = FontWeight.SemiBold,
         color = NoorColor.inkSecondary,
         modifier = Modifier
             .padding(start = 12.dp, end = 12.dp, top = 14.dp, bottom = 6.dp)
             .semantics { heading() })
}

@Composable
private fun SectionFooter(text: String) {
    Text(text, fontSize = 12.sp, color = NoorColor.inkSecondary,
         modifier = Modifier.padding(horizontal = 12.dp, vertical = 6.dp))
}

@Composable
private fun ReciterRow(reciter: ReciterA, onDismiss: () -> Unit) {
    val selected = reciter.id == NoorPlayer.reciter.id
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 48.dp)
            .clip(RoundedCornerShape(12.dp))
            .selectable(selected = selected, role = Role.RadioButton) {
                NoorPlayer.selectReciter(reciter); onDismiss()
            }
            .background(
                if (selected) NoorColor.stateReciting
                else NoorColor.bgPrimary,
                RoundedCornerShape(12.dp))
            .padding(horizontal = 12.dp, vertical = 12.dp)
    ) {
        if (reciter.flag.isEmpty()) {
            // Vector fallback — never an emoji glyph as icon.
            Icon(
                painterResource(R.drawable.ic_mic),
                contentDescription = null,
                tint = NoorColor.accentPrimary,
                modifier = Modifier.size(20.dp))
        } else {
            // Decorative: the name says who it is; TalkBack would
            // otherwise read out "flag: …" before every reciter.
            Text(reciter.flag, fontSize = 20.sp, modifier = Modifier.clearAndSetSemantics {})
        }
        Column(Modifier.weight(1f)) {
            Text(reciter.localizedName, fontSize = 15.sp,
                 fontWeight = if (selected) FontWeight.Bold
                              else FontWeight.Normal,
                 color = NoorColor.inkPrimary)
            Text(reciter.secondaryName, fontSize = 12.sp,
                 color = NoorColor.inkSecondary)
        }
        if (selected) SelectedDot()
    }
}

/// One translated-reading option ("Off" first). Selecting collapses the
/// section but keeps the sheet open — it is a modifier on top of the
/// reciter, not a replacement.
@Composable
private fun TranslationRow(voice: TranslationVoice, onSelected: () -> Unit) {
    val selected = voice == NoorPlayer.translation
    val label = if (voice == TranslationVoice.NONE) stringResource(R.string.g1_off)
                else voice.localizedName
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 48.dp)
            .clip(RoundedCornerShape(12.dp))
            .selectable(selected = selected, role = Role.RadioButton) {
                NoorPlayer.selectTranslation(voice); onSelected()
            }
            .background(
                if (selected) NoorColor.stateReciting
                else NoorColor.bgPrimary,
                RoundedCornerShape(12.dp))
            .padding(horizontal = 12.dp, vertical = 12.dp)
    ) {
        Icon(
            painterResource(R.drawable.ic_translate),
            contentDescription = null,
            tint = if (voice == TranslationVoice.NONE) NoorColor.inkSecondary
                   else NoorColor.accentPrimary,
            modifier = Modifier.size(20.dp))
        Text(label, fontSize = 15.sp,
             fontWeight = if (selected) FontWeight.Bold else FontWeight.Normal,
             color = NoorColor.inkPrimary,
             modifier = Modifier.weight(1f))
        if (selected) SelectedDot()
    }
}

@Composable
private fun SelectedDot() {
    androidx.compose.foundation.layout.Box(
        Modifier.size(10.dp).background(NoorColor.accentPrimary, CircleShape))
}
