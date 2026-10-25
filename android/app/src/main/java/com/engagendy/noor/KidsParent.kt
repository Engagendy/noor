package com.engagendy.noor

import android.os.SystemClock
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.foundation.selection.toggleable
import androidx.compose.ui.semantics.Role
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

// ── The gate ─────────────────────────────────────────────────────────────

/// The one door out of kids mode (and into the parent settings from inside
/// it). With a parent PIN set, ONLY the PIN opens it — there is no fallback
/// to the arithmetic question, which a determined older child can solve.
/// Without a PIN, the arithmetic gate stays as before.
@Composable
fun KidsGate(onPass: () -> Unit, onDismiss: () -> Unit) {
    val context = LocalContext.current
    // "pin" → the PIN pad; "reset" → choose a new PIN after the device
    // owner proved themself; "arith" → last resort for a device with no
    // screen lock at all (only reachable through "Forgot PIN").
    var stage by remember { mutableStateOf(if (KidsStore.hasPin) "pin" else "arith") }
    val title = stringResource(R.string.kids_forgot_prompt_title)
    val subtitle = stringResource(R.string.kids_forgot_prompt_subtitle)
    when (stage) {
        "pin" -> PinVerifyDialog(
            title = stringResource(R.string.kids_pin_enter),
            footer = stringResource(R.string.kids_pin_footer),
            onPass = onPass,
            onDismiss = onDismiss,
            onForgot = {
                if (!DeviceOwnerAuth.available(context)) {
                    stage = "arith"
                } else {
                    DeviceOwnerAuth.prompt(context, title, subtitle) { stage = "reset" }
                }
            })
        "reset" -> PinSetDialog(
            onDone = { pin ->
                KidsStore.setPin(context, pin)
                onPass()
            },
            onDismiss = onDismiss)
        else -> ParentalGate(
            onPass = {
                // With a forgotten PIN, the sum leads to a new PIN first.
                if (KidsStore.hasPin) stage = "reset" else onPass()
            },
            // ParentalGate dismisses itself right after a pass; that must
            // not close the gate when we have just moved on to "reset".
            onDismiss = { if (stage != "reset") onDismiss() })
    }
}

/// "Forgot PIN": the device owner re-authenticates with their own
/// biometrics or screen lock (BiometricPrompt, entirely on-device).
object DeviceOwnerAuth {
    private fun authenticators(): Int =
        if (android.os.Build.VERSION.SDK_INT >= 30)
            androidx.biometric.BiometricManager.Authenticators.BIOMETRIC_STRONG or
                androidx.biometric.BiometricManager.Authenticators.DEVICE_CREDENTIAL
        // STRONG|DEVICE_CREDENTIAL is not supported before API 30.
        else androidx.biometric.BiometricManager.Authenticators.BIOMETRIC_WEAK or
            androidx.biometric.BiometricManager.Authenticators.DEVICE_CREDENTIAL

    private fun activity(context: android.content.Context): androidx.fragment.app.FragmentActivity? {
        var current: android.content.Context? = context
        while (current is android.content.ContextWrapper) {
            if (current is androidx.fragment.app.FragmentActivity) return current
            current = current.baseContext
        }
        return null
    }

    /// False when the device has no lock screen (or no usable activity).
    fun available(context: android.content.Context): Boolean =
        activity(context) != null &&
            androidx.biometric.BiometricManager.from(context).canAuthenticate(authenticators()) ==
            androidx.biometric.BiometricManager.BIOMETRIC_SUCCESS

    fun prompt(context: android.content.Context, title: String, subtitle: String, onSuccess: () -> Unit) {
        val activity = activity(context) ?: return
        val prompt = androidx.biometric.BiometricPrompt(
            activity,
            androidx.core.content.ContextCompat.getMainExecutor(activity),
            object : androidx.biometric.BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(
                    result: androidx.biometric.BiometricPrompt.AuthenticationResult,
                ) = onSuccess()
            })
        val info = androidx.biometric.BiometricPrompt.PromptInfo.Builder()
            .setTitle(title)
            .setSubtitle(subtitle)
            // No negative button: DEVICE_CREDENTIAL provides its own way out.
            .setAllowedAuthenticators(authenticators())
            .build()
        prompt.authenticate(info)
    }
}

/// Asks for the current PIN. Five misses lock the pad for 30 seconds
/// (`KidsStore.checkPin` keeps the count, so closing the pad does not
/// reset it). A miss clears the dots, shakes them and buzzes.
@Composable
fun PinVerifyDialog(
    title: String,
    footer: String?,
    onPass: () -> Unit,
    onDismiss: () -> Unit,
    onForgot: (() -> Unit)? = null,
) {
    var pin by remember { mutableStateOf("") }
    var wrong by remember { mutableStateOf(false) }
    var shake by remember { mutableIntStateOf(0) }
    val haptic = LocalHapticFeedback.current

    val lockedUntil = KidsStore.lockedUntil
    var now by remember { mutableLongStateOf(SystemClock.elapsedRealtime()) }
    LaunchedEffect(lockedUntil) {
        now = SystemClock.elapsedRealtime()
        while (now < lockedUntil) {
            delay(250)
            now = SystemClock.elapsedRealtime()
        }
    }
    val secondsLeft = ((lockedUntil - now).coerceAtLeast(0L) + 999L) / 1000L
    val locked = secondsLeft > 0

    fun submit() {
        when (KidsStore.checkPin(pin)) {
            KidsStore.PinCheck.OK -> {
                onPass()
                onDismiss()
            }
            KidsStore.PinCheck.WRONG, KidsStore.PinCheck.LOCKED -> {
                pin = ""
                wrong = true
                shake++
                haptic.performHapticFeedback(HapticFeedbackType.LongPress)
            }
        }
    }

    PinPadDialog(
        title = title,
        message = when {
            locked -> stringResource(R.string.kids_pin_cooldown, secondsLeft.toInt().localizedDigits())
            wrong -> stringResource(R.string.kids_pin_wrong)
            else -> null
        },
        isError = locked || wrong,
        entered = pin.length,
        shake = shake,
        enabled = !locked,
        okEnabled = !locked && pin.length >= KidsStore.PIN_MIN,
        footer = footer,
        onDigit = { if (pin.length < KidsStore.PIN_MAX) { pin += it; wrong = false } },
        onDelete = { pin = pin.dropLast(1) },
        onOk = ::submit,
        onDismiss = onDismiss,
        secondary = onForgot?.let { stringResource(R.string.kids_forgot_pin) to it })
}

/// Choose a new PIN: 4–6 digits, entered twice.
@Composable
fun PinSetDialog(onDone: (String) -> Unit, onDismiss: () -> Unit) {
    var first by remember { mutableStateOf<String?>(null) }
    var pin by remember { mutableStateOf("") }
    var mismatch by remember { mutableStateOf(false) }
    var shake by remember { mutableIntStateOf(0) }
    val haptic = LocalHapticFeedback.current

    fun submit() {
        val chosen = first
        if (chosen == null) {
            first = pin
            pin = ""
            mismatch = false
        } else if (chosen == pin) {
            onDone(pin)
            onDismiss()
        } else {
            first = null
            pin = ""
            mismatch = true
            shake++
            haptic.performHapticFeedback(HapticFeedbackType.LongPress)
        }
    }

    PinPadDialog(
        title = stringResource(
            if (first == null) R.string.kids_pin_new else R.string.kids_pin_confirm),
        message = if (mismatch) stringResource(R.string.kids_pin_mismatch)
                  else stringResource(R.string.kids_pin_length_hint,
                      KidsStore.PIN_MIN.localizedDigits(), KidsStore.PIN_MAX.localizedDigits()),
        isError = mismatch,
        entered = pin.length,
        shake = shake,
        enabled = true,
        okEnabled = pin.length >= KidsStore.PIN_MIN,
        footer = null,
        onDigit = { if (pin.length < KidsStore.PIN_MAX) pin += it },
        onDelete = { pin = pin.dropLast(1) },
        onOk = ::submit,
        onDismiss = onDismiss)
}

@Composable
private fun PinPadDialog(
    title: String,
    message: String?,
    isError: Boolean,
    entered: Int,
    shake: Int,
    enabled: Boolean,
    okEnabled: Boolean,
    footer: String?,
    onDigit: (Char) -> Unit,
    onDelete: () -> Unit,
    onOk: () -> Unit,
    onDismiss: () -> Unit,
    secondary: Pair<String, () -> Unit>? = null,
) {
    val offset = remember { Animatable(0f) }
    LaunchedEffect(shake) {
        if (shake == 0) return@LaunchedEffect
        for (x in listOf(-14f, 14f, -10f, 10f, -5f, 5f, 0f)) offset.animateTo(x, tween(40))
    }
    val density = LocalDensity.current
    val dotsLabel = stringResource(R.string.kids_pin_dots, entered.localizedDigits())

    Dialog(onDismissRequest = onDismiss) {
        androidx.compose.material3.Surface(shape = RoundedCornerShape(20.dp), color = NoorColor.bgPrimary) {
            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                modifier = Modifier.padding(20.dp).verticalScroll(rememberScrollState())
            ) {
                Text(
                    title,
                    fontSize = 18.sp,
                    fontWeight = FontWeight.Bold,
                    color = NoorColor.inkPrimary,
                    textAlign = TextAlign.Center,
                    modifier = Modifier.fillMaxWidth().semantics { heading() })
                Spacer(Modifier.height(16.dp))
                // Dots: at least four slots, growing to six as digits come.
                Row(
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    modifier = Modifier
                        .graphicsLayer { translationX = with(density) { offset.value.dp.toPx() } }
                        .semantics { contentDescription = dotsLabel }
                ) {
                    repeat(maxOf(KidsStore.PIN_MIN, entered)) { index ->
                        val filled = index < entered
                        Box(
                            Modifier
                                .size(14.dp)
                                .clip(CircleShape)
                                .background(
                                    if (filled) NoorColor.accentPrimary else NoorColor.bgPrimary,
                                    CircleShape)
                                .border(1.5.dp, NoorColor.accentPrimary, CircleShape))
                    }
                }
                Box(Modifier.heightIn(min = 40.dp).padding(top = 10.dp), contentAlignment = Alignment.Center) {
                    if (message != null) {
                        Text(
                            message,
                            fontSize = 13.sp,
                            lineHeight = 18.sp,
                            textAlign = TextAlign.Center,
                            color = if (isError) NoorColor.accentGold else NoorColor.inkSecondary,
                            modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite })
                    }
                }
                // Phone keypads read 1-2-3 left to right in every language.
                CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
                    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        listOf("123", "456", "789").forEach { row ->
                            Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                                row.forEach { d -> PinKey(enabled, d.digitToInt().localizedDigits()) { onDigit(d) } }
                            }
                        }
                        Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                            PinKey(enabled, null, stringResource(R.string.kids_pin_delete), onClick = onDelete)
                            PinKey(enabled, 0.localizedDigits()) { onDigit('0') }
                            PinKey(okEnabled, null, stringResource(R.string.kids_pin_ok), ok = true, onClick = onOk)
                        }
                    }
                }
                if (footer != null) {
                    Text(
                        footer,
                        fontSize = 12.sp,
                        lineHeight = 17.sp,
                        textAlign = TextAlign.Center,
                        color = NoorColor.inkSecondary,
                        modifier = Modifier.padding(top = 14.dp))
                }
                if (secondary != null) {
                    Box(
                        contentAlignment = Alignment.Center,
                        modifier = Modifier
                            .padding(top = 6.dp)
                            .heightIn(min = 48.dp)
                            .clip(RoundedCornerShape(12.dp))
                            .clickable(onClick = secondary.second)
                            .padding(horizontal = 12.dp)
                    ) {
                        Text(secondary.first, fontSize = 15.sp, fontWeight = FontWeight.SemiBold,
                             color = NoorColor.accentPrimary)
                    }
                }
                Spacer(Modifier.height(14.dp))
                GateButton(
                    label = stringResource(R.string.g2_cancel),
                    filled = false,
                    modifier = Modifier.fillMaxWidth(),
                    onClick = onDismiss)
            }
        }
    }
}

@Composable
private fun PinKey(
    enabled: Boolean,
    label: String?,
    description: String? = null,
    ok: Boolean = false,
    onClick: () -> Unit,
) {
    Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier
            .size(64.dp)
            .clip(CircleShape)
            .background(
                when {
                    ok && enabled -> NoorColor.accentPrimary
                    ok -> NoorColor.inkSecondary.copy(alpha = 0.3f)
                    else -> NoorColor.bgElevated
                },
                CircleShape)
            .clickable(enabled = enabled, onClick = onClick)
            .let { m -> if (description != null) m.semantics { contentDescription = description } else m }
    ) {
        when {
            label != null -> Text(
                label,
                fontSize = 26.sp,
                fontWeight = FontWeight.SemiBold,
                color = if (enabled) NoorColor.inkPrimary else NoorColor.inkSecondary)
            ok -> Icon(
                painterResource(R.drawable.ic_check),
                contentDescription = null,
                tint = NoorColor.bgPrimary,
                modifier = Modifier.size(24.dp))
            else -> Icon(
                painterResource(R.drawable.ic_backspace),
                contentDescription = null,
                tint = NoorColor.inkSecondary,
                modifier = Modifier.size(24.dp))
        }
    }
}

// ── Inside kids mode ─────────────────────────────────────────────────────

/// Behind the gate in the kids shell: leave kids mode, or manage children
/// and the PIN without leaving.
@Composable
fun KidsGrownUpMenu(onLeave: () -> Unit, onManage: () -> Unit, onDismiss: () -> Unit) {
    Dialog(onDismissRequest = onDismiss) {
        androidx.compose.material3.Surface(shape = RoundedCornerShape(20.dp), color = NoorColor.bgPrimary) {
            Column(Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(
                    stringResource(R.string.kids_grownup),
                    fontSize = 18.sp,
                    fontWeight = FontWeight.Bold,
                    color = NoorColor.inkPrimary,
                    modifier = Modifier.semantics { heading() })
                GateButton(stringResource(R.string.kids_parent_title), filled = false,
                           modifier = Modifier.fillMaxWidth(), onClick = onManage)
                GateButton(stringResource(R.string.kids_leave), filled = true,
                           modifier = Modifier.fillMaxWidth(), onClick = onLeave)
                GateButton(stringResource(R.string.g2_cancel), filled = false,
                           modifier = Modifier.fillMaxWidth(), onClick = onDismiss)
            }
        }
    }
}

/// "Who is reading?" — the child picks themself. Not gated: switching
/// children is not a way out of kids mode.
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun KidsChildSwitcher(onDismiss: () -> Unit) {
    val context = LocalContext.current
    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = NoorColor.bgPrimary) {
        Column(
            Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp)
                .padding(bottom = 32.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Text(
                stringResource(R.string.kids_switch_title),
                fontSize = 22.sp,
                fontWeight = FontWeight.Bold,
                color = NoorColor.inkPrimary,
                modifier = Modifier.semantics { heading() })
            val activeId = KidsStore.activeProfile?.id
            KidsStore.profiles.forEach { profile ->
                KidsChildRow(profile, active = profile.id == activeId) {
                    KidsStore.activate(context, profile.id)
                    onDismiss()
                }
            }
        }
    }
}

/// One child in "Who is reading?": name, age and star total, the active
/// child filled with the accent and ticked. Shared by the in-shell
/// switcher sheet and the full-screen entry picker. 72dp tall.
@Composable
internal fun KidsChildRow(profile: KidsProfile, active: Boolean, onClick: () -> Unit) {
    val shape = RoundedCornerShape(20.dp)
    val ink = if (active) NoorColor.bgPrimary else NoorColor.inkPrimary
    val ageText = stringResource(R.string.kids_age_years, profile.age.localizedDigits())
    val a11y = stringResource(R.string.kids_picker_row_a11y, profile.name, ageText,
                              profile.totalStars.localizedDigits())
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(14.dp),
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 72.dp)
            .clip(shape)
            .background(if (active) NoorColor.accentPrimary else NoorColor.bgElevated, shape)
            .clickable(onClick = onClick)
            .semantics(mergeDescendants = true) {
                contentDescription = a11y
                selected = active
            }
            .padding(horizontal = 18.dp, vertical = 14.dp)
    ) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                profile.name,
                fontSize = 22.sp,
                fontWeight = FontWeight.Bold,
                color = ink,
                maxLines = 1)
            Text(
                ageText,
                fontSize = 15.sp,
                color = if (active) NoorColor.bgPrimary.copy(alpha = 0.85f) else NoorColor.inkSecondary)
        }
        GoldStar(earned = true, size = 22.dp)
        Text(
            profile.totalStars.localizedDigits(),
            fontSize = 18.sp,
            fontWeight = FontWeight.Bold,
            color = ink)
        if (active) {
            Icon(
                painterResource(R.drawable.ic_check),
                contentDescription = null,
                tint = NoorColor.bgPrimary,
                modifier = Modifier.size(22.dp))
        }
    }
}

/// The full-screen "Who is reading?" shown on every entry into kids mode
/// when there is more than one child (`KidsMode.needsChildPicker`). Never
/// gated — choosing a child is not a way out. A tap picks and opens the
/// shell; system back is swallowed by the shell's root handler, so the
/// only way forward is choosing.
@Composable
fun KidsChildPicker(modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val activeId = KidsStore.activeProfile?.id
    Column(
        modifier
            .fillMaxSize()
            .background(NoorColor.bgPrimary)
            .statusBarsPadding()
            .navigationBarsPadding()
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 20.dp, vertical = 24.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp)
    ) {
        Spacer(Modifier.height(24.dp))
        Text(
            stringResource(R.string.kids_switch_title),
            fontSize = 30.sp,
            fontWeight = FontWeight.Bold,
            color = NoorColor.accentPrimary,
            textAlign = TextAlign.Center,
            modifier = Modifier
                .fillMaxWidth()
                .semantics { heading() })
        Text(
            stringResource(R.string.kids_picker_hint),
            fontSize = 17.sp,
            color = NoorColor.inkSecondary,
            textAlign = TextAlign.Center,
            modifier = Modifier.fillMaxWidth())
        Spacer(Modifier.height(8.dp))
        KidsStore.profiles.forEach { profile ->
            KidsChildRow(profile, active = profile.id == activeId) {
                KidsStore.pickChild(context, profile.id)
            }
        }
    }
}

// ── Parent settings ──────────────────────────────────────────────────────

/// Parent PIN, the children, and backup — opened from Settings › Kids mode
/// or, behind the gate, from inside the kids shell.
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun KidsParentSheet(onDismiss: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    // "set" | "change" | "change.new" | "remove"
    var pinFlow by remember { mutableStateOf<String?>(null) }
    var verified by remember { mutableStateOf(false) }
    var editing by remember { mutableStateOf<KidsProfile?>(null) }
    var adding by remember { mutableStateOf(false) }
    var pendingImport by remember { mutableStateOf<KidsStore.ImportBundle?>(null) }
    var reportFor by remember { mutableStateOf<String?>(null) }

    val exportDone = stringResource(R.string.kids_export_done)
    val forgotTitle = stringResource(R.string.kids_forgot_prompt_title)
    val forgotSubtitle = stringResource(R.string.kids_forgot_prompt_subtitle)
    val ioFailed = stringResource(R.string.kids_backup_failed)
    val importInvalid = stringResource(R.string.kids_import_invalid)
    val importDone = stringResource(R.string.kids_import_done)

    val exporter = rememberLauncherForActivityResult(
        ActivityResultContracts.CreateDocument("application/json")
    ) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        val text = KidsStore.exportJson()
        scope.launch {
            val ok = withContext(Dispatchers.IO) {
                runCatching {
                    context.contentResolver.openOutputStream(uri, "wt")!!.use {
                        it.write(text.toByteArray(Charsets.UTF_8))
                    }
                }.isSuccess
            }
            Toast.makeText(context, if (ok) exportDone else ioFailed, Toast.LENGTH_SHORT).show()
        }
    }
    val importer = rememberLauncherForActivityResult(
        ActivityResultContracts.OpenDocument()
    ) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            val bundle = withContext(Dispatchers.IO) {
                runCatching {
                    context.contentResolver.openInputStream(uri)!!.use { stream ->
                        // A kids backup is a few KB; refuse anything huge.
                        val bytes = stream.readBytes()
                        if (bytes.size > 1_000_000) null
                        else KidsStore.parseImport(bytes.toString(Charsets.UTF_8))
                    }
                }.getOrNull()
            }
            when {
                bundle == null -> Toast.makeText(context, importInvalid, Toast.LENGTH_LONG).show()
                bundle.changesPin -> pendingImport = bundle
                else -> {
                    KidsStore.applyImport(context, bundle, replacePin = false)
                    Toast.makeText(context, importDone, Toast.LENGTH_SHORT).show()
                }
            }
        }
    }

    when (pinFlow) {
        "set", "change.new" -> PinSetDialog(
            onDone = { KidsStore.setPin(context, it) },
            onDismiss = { pinFlow = null })
        "change", "remove" -> PinVerifyDialog(
            title = stringResource(R.string.kids_pin_enter_current),
            footer = null,
            onPass = {
                if (pinFlow == "remove") KidsStore.removePin(context) else verified = true
            },
            // onPass runs first; a passed "change" moves on to the new PIN.
            onDismiss = {
                pinFlow = if (pinFlow == "change" && verified) "change.new" else null
                verified = false
            },
            // Forgot the current PIN: the device owner's own screen lock
            // stands in for it (no arithmetic shortcut here — kids mode is
            // already a grown-up's screen when this sheet is open).
            onForgot = if (DeviceOwnerAuth.available(context)) {
                {
                    val flow = pinFlow
                    DeviceOwnerAuth.prompt(context, forgotTitle, forgotSubtitle) {
                        if (flow == "remove") {
                            KidsStore.removePin(context)
                            pinFlow = null
                        } else {
                            pinFlow = "change.new"
                        }
                    }
                }
            } else null)
    }
    reportFor?.let { id -> KidsReportsHost(childId = id, onDismiss = { reportFor = null }) }
    if (adding) ChildEditDialog(profile = null, onDismiss = { adding = false })
    editing?.let { profile -> ChildEditDialog(profile = profile, onDismiss = { editing = null }) }
    pendingImport?.let { bundle ->
        KidsConfirmDialog(
            title = stringResource(R.string.kids_import_pin_title),
            body = stringResource(R.string.kids_import_pin_body),
            confirm = stringResource(R.string.kids_import_pin_replace),
            dismiss = stringResource(R.string.kids_import_pin_keep),
            onConfirm = {
                KidsStore.applyImport(context, bundle, replacePin = true)
                pendingImport = null
                Toast.makeText(context, importDone, Toast.LENGTH_SHORT).show()
            },
            onDismiss = {
                KidsStore.applyImport(context, bundle, replacePin = false)
                pendingImport = null
                Toast.makeText(context, importDone, Toast.LENGTH_SHORT).show()
            })
    }

    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = NoorColor.bgPrimary) {
        Column(
            Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp)
                .padding(bottom = 32.dp)
        ) {
            Text(
                stringResource(R.string.kids_parent_title),
                fontSize = 20.sp,
                fontWeight = FontWeight.Bold,
                color = NoorColor.inkPrimary,
                modifier = Modifier.semantics { heading() })

            ParentSectionTitle(stringResource(R.string.kids_pin_title))
            ParentCard {
                ParentRow(
                    title = stringResource(R.string.kids_pin_title),
                    value = stringResource(if (KidsStore.hasPin) R.string.kids_pin_on else R.string.kids_pin_off),
                    onClick = null)
                ParentDivider()
                if (KidsStore.hasPin) {
                    ParentRow(stringResource(R.string.kids_pin_change), onClick = { pinFlow = "change" })
                    ParentDivider()
                    ParentRow(stringResource(R.string.kids_pin_remove), onClick = { pinFlow = "remove" })
                } else {
                    ParentRow(stringResource(R.string.kids_pin_set), onClick = { pinFlow = "set" })
                }
            }
            ParentFooter(stringResource(R.string.kids_pin_settings_footer))

            ParentSectionTitle(stringResource(R.string.kids_children))
            ParentCard {
                val activeId = KidsStore.activeProfile?.id
                KidsStore.profiles.forEach { profile ->
                    ChildRow(
                        profile = profile,
                        active = profile.id == activeId,
                        onActivate = { KidsStore.activate(context, profile.id) },
                        onProgress = { reportFor = profile.id },
                        onEdit = { editing = profile })
                    ParentDivider()
                }
                ParentRow(stringResource(R.string.kids_child_add), accent = true, onClick = { adding = true })
            }
            ParentFooter(stringResource(R.string.kids_children_footer))

            ParentSectionTitle(stringResource(R.string.kids_backup_title))
            ParentCard {
                ParentRow(stringResource(R.string.kids_export), onClick = {
                    val date = SimpleDateFormat("yyyyMMdd", Locale.ROOT).format(Date())
                    exporter.launch("noor-kids-$date.json")
                })
                ParentDivider()
                ParentRow(stringResource(R.string.kids_import), onClick = {
                    // Some file managers label .json as text or binary.
                    importer.launch(arrayOf("application/json", "text/plain", "application/octet-stream"))
                })
            }
            ParentFooter(stringResource(R.string.kids_backup_footer))
        }
    }
}

@Composable
private fun ChildRow(
    profile: KidsProfile,
    active: Boolean,
    onActivate: () -> Unit,
    onProgress: () -> Unit,
    onEdit: () -> Unit,
) {
    val detail = stringResource(
        R.string.kids_child_detail,
        profile.age.localizedDigits(),
        profile.totalStars.localizedDigits())
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier.fillMaxWidth().heightIn(min = 56.dp)
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier
                .weight(1f)
                .clickable(onClick = onActivate)
                .semantics { selected = active }
                .padding(start = 16.dp, end = 8.dp, top = 10.dp, bottom = 10.dp)
        ) {
            Column(Modifier.weight(1f)) {
                Text(profile.name, fontSize = 15.sp, fontWeight = FontWeight.SemiBold,
                     color = NoorColor.inkPrimary)
                Text(detail, fontSize = 12.5.sp, color = NoorColor.inkSecondary)
            }
            if (active) {
                Icon(painterResource(R.drawable.ic_check),
                     contentDescription = stringResource(R.string.kids_child_active),
                     tint = NoorColor.accentPrimary, modifier = Modifier.size(20.dp))
            }
        }
        // The progress report (notes, "Recited to me" log) for this child.
        val progressLabel = stringResource(R.string.kids_progress_named, profile.name)
        Box(
            contentAlignment = Alignment.Center,
            modifier = Modifier
                .heightIn(min = 48.dp)
                .clip(RoundedCornerShape(12.dp))
                .clickable(onClick = onProgress)
                .semantics { contentDescription = progressLabel }
                .padding(horizontal = 10.dp)
        ) {
            Text(stringResource(R.string.kids_progress), fontSize = 14.sp,
                 fontWeight = FontWeight.SemiBold, color = NoorColor.accentPrimary)
        }
        Box(
            contentAlignment = Alignment.Center,
            modifier = Modifier
                .size(48.dp)
                .clip(CircleShape)
                .clickable(onClick = onEdit)
        ) {
            Icon(painterResource(R.drawable.ic_pencil),
                 contentDescription = stringResource(R.string.kids_child_edit_named, profile.name),
                 tint = NoorColor.accentPrimary, modifier = Modifier.size(20.dp))
        }
        Spacer(Modifier.size(4.dp))
    }
}

/// Add (profile == null) or edit a child: name, age, and — when there is
/// more than one child — delete, with a confirmation step.
@Composable
private fun ChildEditDialog(profile: KidsProfile?, onDismiss: () -> Unit) {
    val context = LocalContext.current
    var name by remember { mutableStateOf(profile?.name.orEmpty()) }
    var age by remember { mutableIntStateOf(profile?.age ?: KidsMode.DEFAULT_AGE) }
    var showNotes by remember { mutableStateOf(profile?.showNotesToChild ?: false) }
    var confirmDelete by remember { mutableStateOf(false) }
    val keyboard = LocalSoftwareKeyboardController.current
    val focusManager = LocalFocusManager.current
    val canDelete = profile != null && KidsStore.profiles.size > 1

    if (confirmDelete && profile != null) {
        KidsConfirmDialog(
            title = stringResource(R.string.kids_child_delete_title, profile.name),
            body = stringResource(R.string.kids_child_delete_body),
            confirm = stringResource(R.string.kids_child_delete),
            dismiss = stringResource(R.string.g2_cancel),
            onConfirm = {
                KidsStore.deleteProfile(context, profile.id)
                confirmDelete = false
                onDismiss()
            },
            onDismiss = { confirmDelete = false })
        return
    }

    Dialog(onDismissRequest = onDismiss) {
        androidx.compose.material3.Surface(shape = RoundedCornerShape(20.dp), color = NoorColor.bgPrimary) {
            Column(Modifier.padding(20.dp).verticalScroll(rememberScrollState())) {
                Text(
                    stringResource(if (profile == null) R.string.kids_child_add else R.string.kids_child_edit),
                    fontSize = 18.sp,
                    fontWeight = FontWeight.Bold,
                    color = NoorColor.inkPrimary,
                    modifier = Modifier.semantics { heading() })
                Spacer(Modifier.height(14.dp))
                val nameLabel = stringResource(R.string.kids_child_name)
                BasicTextField(
                    value = name,
                    onValueChange = { name = it.take(40) },
                    singleLine = true,
                    textStyle = TextStyle(
                        fontSize = 18.sp,
                        color = NoorColor.inkPrimary,
                        fontFamily = NoorFont.family),
                    keyboardOptions = KeyboardOptions(
                        capitalization = KeyboardCapitalization.Words,
                        imeAction = ImeAction.Done),
                    // The dialog does not lift above the keyboard, so Done
                    // must put it away to uncover the age chips and Save.
                    keyboardActions = KeyboardActions(onDone = {
                        keyboard?.hide()
                        focusManager.clearFocus()
                    }),
                    decorationBox = { inner ->
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .heightIn(min = 48.dp)
                                .background(NoorColor.bgElevated, RoundedCornerShape(14.dp))
                                .padding(horizontal = 16.dp, vertical = 14.dp)
                        ) {
                            if (name.isEmpty()) {
                                Text(nameLabel, fontSize = 17.sp, color = NoorColor.inkSecondary)
                            }
                            inner()
                        }
                    },
                    modifier = Modifier.fillMaxWidth().semantics { contentDescription = nameLabel })
                Spacer(Modifier.height(16.dp))
                Text(stringResource(R.string.kids_child_age), fontSize = 14.sp,
                     color = NoorColor.inkSecondary, modifier = Modifier.padding(bottom = 8.dp))
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    KidsMode.ages.chunked(3).forEach { row ->
                        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            row.forEach { value ->
                                AgeChip(value = value, selected = value == age,
                                        modifier = Modifier.weight(1f)) { age = value }
                            }
                            repeat(3 - row.size) { Spacer(Modifier.weight(1f)) }
                        }
                    }
                }
                if (profile != null) {
                    // Whether the child sees a small dot on ayat a parent
                    // left an open note on. Off by default.
                    Spacer(Modifier.height(12.dp))
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(min = 48.dp)
                            .clip(RoundedCornerShape(14.dp))
                            .toggleable(value = showNotes, role = Role.Switch) { showNotes = it }
                            .padding(horizontal = 4.dp, vertical = 6.dp)
                    ) {
                        Column(Modifier.weight(1f).padding(end = 12.dp)) {
                            Text(stringResource(R.string.kids_show_notes), fontSize = 15.sp,
                                 color = NoorColor.inkPrimary)
                            Text(stringResource(R.string.kids_show_notes_hint), fontSize = 12.5.sp,
                                 lineHeight = 17.sp, color = NoorColor.inkSecondary)
                        }
                        Switch(checked = showNotes, onCheckedChange = null,
                               colors = SwitchDefaults.colors(
                                   checkedTrackColor = NoorColor.accentPrimary,
                                   checkedThumbColor = NoorColor.bgElevated))
                    }
                }
                Spacer(Modifier.height(18.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    GateButton(stringResource(R.string.g2_cancel), filled = false,
                               modifier = Modifier.weight(1f), onClick = onDismiss)
                    GateButton(stringResource(R.string.kids_child_save), filled = true,
                               enabled = name.isNotBlank(),
                               modifier = Modifier.weight(1f)) {
                        if (profile == null) KidsStore.addProfile(context, name, age)
                        else KidsStore.editProfile(context, profile.id, name, age, showNotes)
                        onDismiss()
                    }
                }
                if (canDelete) {
                    Spacer(Modifier.height(10.dp))
                    GateButton(stringResource(R.string.kids_child_delete), filled = false,
                               modifier = Modifier.fillMaxWidth()) { confirmDelete = true }
                }
            }
        }
    }
}

@Composable
internal fun KidsConfirmDialog(
    title: String,
    body: String,
    confirm: String,
    dismiss: String,
    onConfirm: () -> Unit,
    onDismiss: () -> Unit,
) {
    Dialog(onDismissRequest = onDismiss) {
        androidx.compose.material3.Surface(shape = RoundedCornerShape(20.dp), color = NoorColor.bgPrimary) {
            Column(Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(title, fontSize = 18.sp, fontWeight = FontWeight.Bold, color = NoorColor.inkPrimary,
                     modifier = Modifier.semantics { heading() })
                Text(body, fontSize = 14.sp, lineHeight = 20.sp, color = NoorColor.inkSecondary)
                GateButton(confirm, filled = true, modifier = Modifier.fillMaxWidth(), onClick = onConfirm)
                GateButton(dismiss, filled = false, modifier = Modifier.fillMaxWidth(), onClick = onDismiss)
            }
        }
    }
}

// Small copies of the Settings row styles (those are private to
// SettingsScreen.kt), so the sheet reads as part of Settings.

@Composable
private fun ParentSectionTitle(title: String) {
    Text(title, fontSize = 13.sp, fontWeight = FontWeight.SemiBold,
         color = NoorColor.inkSecondary,
         modifier = Modifier.padding(top = 18.dp, bottom = 8.dp).semantics { heading() })
}

@Composable
private fun ParentFooter(text: String) {
    Text(text, fontSize = 12.sp, color = NoorColor.inkSecondary, lineHeight = 18.sp,
         modifier = Modifier.padding(top = 8.dp, start = 4.dp, end = 4.dp))
}

@Composable
private fun ParentCard(content: @Composable () -> Unit) {
    Column(
        Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(14.dp))
            .background(NoorColor.bgElevated, RoundedCornerShape(14.dp))
    ) { content() }
}

@Composable
private fun ParentDivider() = HorizontalDivider(color = NoorColor.inkPrimary.copy(alpha = 0.06f))

@Composable
private fun ParentRow(
    title: String,
    value: String? = null,
    accent: Boolean = false,
    onClick: (() -> Unit)?,
) {
    Row(
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier
            .fillMaxWidth()
            .let { if (onClick != null) it.clickable(onClick = onClick) else it }
            .heightIn(min = 48.dp)
            .padding(horizontal = 16.dp, vertical = 13.dp)
    ) {
        Text(title, fontSize = 15.sp,
             fontWeight = if (accent) FontWeight.SemiBold else FontWeight.Normal,
             color = if (accent) NoorColor.accentPrimary else NoorColor.inkPrimary)
        if (value != null) Text(value, fontSize = 14.sp, color = NoorColor.inkSecondary)
        else if (onClick != null) {
            Icon(painterResource(NoorIcons.chevronForward()), contentDescription = null,
                 tint = NoorColor.accentPrimary, modifier = Modifier.size(16.dp))
        }
    }
}
