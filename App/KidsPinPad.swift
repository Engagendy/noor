import DesignSystem
import LocalAuthentication
import SwiftUI

// MARK: - PIN pad

/// Large-key numeric pad with entry dots. Dumb: the caller decides what a
/// submitted PIN means (`onSubmit` returns false for "wrong" → error
/// haptic, cleared entry). With `limitsAttempts`, five wrong tries lock
/// the pad for 30 seconds (persisted, see `KidsPinAttempts`).
struct KidsPinPad: View {
    let title: Text
    var message: Text? = nil
    var footer: Text? = nil
    var limitsAttempts = false
    /// An optional quiet link under the keypad (the gate's "Forgot PIN").
    var secondaryAction: (label: Text, action: () -> Void)? = nil
    let onSubmit: (String) -> Bool
    let onCancel: () -> Void

    @State private var entry = ""
    @State private var showError = false
    @State private var errorTrigger = 0
    @State private var attempts = KidsPinAttempts.load()
    @Environment(\.locale) private var locale

    private var isArabicUI: Bool { locale.language.languageCode?.identifier == "ar" }
    private let keySize: CGFloat = 72

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let locked = limitsAttempts && attempts.isLocked(now: context.date)
            VStack(spacing: 20) {
                MihrabLogoMark(size: 40)
                    .padding(.top, 8)
                    .accessibilityHidden(true)
                title
                    .font(NoorFont.screenTitle)
                    .foregroundStyle(NoorColor.inkPrimary)
                    .multilineTextAlignment(.center)
                if let message {
                    message
                        .font(NoorFont.caption)
                        .foregroundStyle(NoorColor.inkSecondary)
                        .multilineTextAlignment(.center)
                }
                dots
                status(locked: locked, now: context.date)
                keypad(locked: locked)
                Button(action: onCancel) {
                    Text("Cancel")
                        .font(.noorScaled(17))
                        .foregroundStyle(NoorColor.inkSecondary)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: NoorMetrics.minTapTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if let secondaryAction {
                    Button(action: secondaryAction.action) {
                        secondaryAction.label
                            .font(.noorScaled(15, weight: .semibold))
                            .foregroundStyle(NoorColor.accentPrimary)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: NoorMetrics.minTapTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if let footer {
                    footer
                        .font(NoorFont.caption)
                        .foregroundStyle(NoorColor.inkSecondary)
                        .multilineTextAlignment(.center)
                }
            }
        }
        .padding(24)
        .frame(maxWidth: 420)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(NoorColor.bgPrimary)
        .sensoryFeedback(.error, trigger: errorTrigger)
        .animation(.easeInOut(duration: 0.2), value: showError)
    }

    private var dots: some View {
        HStack(spacing: 14) {
            ForEach(0..<max(KidsPin.lengthRange.lowerBound, entry.count), id: \.self) { index in
                Circle()
                    .fill(index < entry.count ? NoorColor.accentPrimary : Color.clear)
                    .overlay(Circle().stroke(NoorColor.accentPrimary.opacity(0.5), lineWidth: 1.5))
                    .frame(width: 16, height: 16)
            }
        }
        .frame(minHeight: 24)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("PIN"))
        .accessibilityValue(Text("\(entry.count) digits entered"))
    }

    @ViewBuilder
    private func status(locked: Bool, now: Date) -> some View {
        Group {
            if locked {
                Text("Too many tries. Try again in \(attempts.secondsRemaining(now: now)) seconds.")
            } else {
                Text("That PIN is not right.")
                    .opacity(showError ? 1 : 0)
            }
        }
        .font(NoorFont.caption)
        .foregroundStyle(NoorColor.inkSecondary)
        .multilineTextAlignment(.center)
        .frame(minHeight: 20)
    }

    private func keypad(locked: Bool) -> some View {
        let rows: [[Int]] = [[1, 2, 3], [4, 5, 6], [7, 8, 9]]
        return VStack(spacing: 14) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: 22) {
                    ForEach(row, id: \.self) { digitKey($0, locked: locked) }
                }
            }
            HStack(spacing: 22) {
                iconKey("delete.left", label: Text("Delete"),
                        enabled: !entry.isEmpty && !locked) {
                    entry.removeLast()
                }
                digitKey(0, locked: locked)
                iconKey("checkmark", label: Text("Done"),
                        enabled: entry.count >= KidsPin.lengthRange.lowerBound && !locked,
                        prominent: true, action: submit)
            }
        }
        // Phone keypads read the same in every language.
        .environment(\.layoutDirection, .leftToRight)
        .opacity(locked ? 0.4 : 1)
    }

    private func digitKey(_ digit: Int, locked: Bool) -> some View {
        Button {
            guard entry.count < KidsPin.lengthRange.upperBound else { return }
            showError = false
            entry.append(String(digit))
        } label: {
            Text(verbatim: isArabicUI ? digit.arabicIndic : String(digit))
                .font(.noorScaled(28, weight: .semibold).monospacedDigit())
                .foregroundStyle(NoorColor.inkPrimary)
                .frame(width: keySize, height: keySize)
                .background(Circle().fill(NoorColor.bgElevated))
                .overlay(Circle().stroke(NoorColor.inkPrimary.opacity(0.1), lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(locked)
        .accessibilityLabel(Text(verbatim: String(digit)))
    }

    private func iconKey(_ symbol: String, label: Text, enabled: Bool,
                         prominent: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(prominent ? NoorColor.bgPrimary : NoorColor.inkPrimary)
                .frame(width: keySize, height: keySize)
                .background(Circle().fill(prominent ? NoorColor.accentPrimary : Color.clear))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(label)
    }

    private func submit() {
        let pin = entry
        entry = ""
        if limitsAttempts, attempts.isLocked() { return }
        if onSubmit(pin) {
            if limitsAttempts {
                attempts.recordSuccess()
                attempts.save()
            }
            showError = false
        } else {
            if limitsAttempts {
                attempts.recordFailure()
                attempts.save()
            }
            showError = true
            errorTrigger += 1
        }
    }
}

// MARK: - Gate

/// What stands between a child and the grown-up side: the parent PIN when
/// one is set, otherwise the arithmetic question.
///
/// "Forgot PIN" never drops to the arithmetic question (a child could
/// solve that and defeat the PIN). It asks the DEVICE OWNER to prove who
/// they are — Face ID / Touch ID / the device passcode, or the account
/// password on a Mac — and then lets them choose a new PIN. Only a device
/// with no passcode at all, where that proof is impossible, falls back to
/// the arithmetic question as the last resort.
struct KidsGateView: View {
    let onSuccess: () -> Void
    let onCancel: () -> Void

    private enum Stage { case pin, newPin, arithmetic }

    @State private var stage: Stage = .pin
    @State private var authFailed = false
    @AppStorage(KidsPin.hashKey) private var pinHashMirror = ""
    @Environment(\.locale) private var locale

    var body: some View {
        if !KidsPin.isSet() || stage == .arithmetic {
            ParentalGateView(onSuccess: onSuccess, onCancel: onCancel)
        } else if stage == .newPin {
            KidsPinSetupSheet(mode: .set, onFinish: {
                // Passed only once a new PIN is actually stored; cancelling
                // the new PIN keeps the gate closed.
                if newPinStored { onSuccess() } else { stage = .pin }
            })
        } else {
            KidsPinPad(
                title: Text("Enter the parent PIN"),
                message: authFailed
                    ? Text("The device owner could not be confirmed.")
                    : nil,
                footer: Text("The PIN can be changed or removed in Settings › Kids mode, on the grown-up side of the app, which opens once kids mode is off."),
                limitsAttempts: true,
                secondaryAction: (label: Text("Forgot PIN"), action: forgotPin),
                onSubmit: { pin in
                    guard KidsPin.check(pin) else { return false }
                    onSuccess()
                    return true
                },
                onCancel: onCancel)
        }
    }

    /// The hash present when "Forgot PIN" started; a different one after
    /// the Set flow means the parent really chose a new PIN.
    @State private var hashBeforeReset: String?
    private var newPinStored: Bool {
        guard let now = KidsPin.storedHash() else { return false }
        return now != hashBeforeReset
    }

    private func forgotPin() {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            if let code = error.map({ LAError.Code(rawValue: $0.code) }),
               code == .passcodeNotSet {
                // No passcode on the device: nothing stronger exists.
                stage = .arithmetic
            } else {
                authFailed = true
            }
            return
        }
        let reason = String(localized: "Confirm it is you to choose a new parent PIN.", locale: locale)
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, _ in
            Task { @MainActor in
                if success {
                    authFailed = false
                    hashBeforeReset = KidsPin.storedHash()
                    // The owner is proven: clear the lockout too.
                    var attempts = KidsPinAttempts.load()
                    attempts.recordSuccess()
                    attempts.save()
                    stage = .newPin
                } else {
                    authFailed = true
                }
            }
        }
    }
}

// MARK: - Set / change / remove

/// Drives the PIN pad through the steps of setting, changing or removing
/// the parent PIN. Change and Remove always start with the current PIN.
struct KidsPinSetupSheet: View {
    enum Mode: Identifiable {
        case set, change, remove
        var id: Self { self }
    }

    private enum Step: Hashable {
        case current, new, confirm(String)
    }

    let mode: Mode
    let onFinish: () -> Void

    @State private var step: Step
    @State private var mismatch = false

    init(mode: Mode, onFinish: @escaping () -> Void) {
        self.mode = mode
        self.onFinish = onFinish
        _step = State(initialValue: mode == .set ? .new : .current)
    }

    var body: some View {
        Group {
            switch step {
            case .current:
                KidsPinPad(
                    title: Text("Enter the current PIN"),
                    limitsAttempts: true,
                    onSubmit: { pin in
                        guard KidsPin.check(pin) else { return false }
                        if mode == .remove {
                            KidsPin.store(nil)
                            onFinish()
                        } else {
                            step = .new
                        }
                        return true
                    },
                    onCancel: onFinish)
            case .new:
                KidsPinPad(
                    title: Text("Choose a new PIN"),
                    message: mismatch
                        ? Text("The two PINs did not match. Please try again.")
                        : Text("Use 4 to 6 digits."),
                    onSubmit: { pin in
                        guard KidsPin.normalized(pin) != nil else { return false }
                        mismatch = false
                        step = .confirm(pin)
                        return true
                    },
                    onCancel: onFinish)
            case .confirm(let first):
                KidsPinPad(
                    title: Text("Enter the new PIN again"),
                    onSubmit: { pin in
                        guard pin == first, KidsPin.setPin(pin) else {
                            mismatch = true
                            step = .new
                            return false
                        }
                        onFinish()
                        return true
                    },
                    onCancel: onFinish)
            }
        }
        .id(step)
    }
}

#Preview("PIN pad — EN LTR") {
    KidsPinPad(title: Text("Enter the parent PIN"),
               footer: Text("The PIN can be changed or removed in Settings › Kids mode, on the grown-up side of the app, which opens once kids mode is off."),
               onSubmit: { _ in false }, onCancel: {})
        .environment(\.locale, Locale(identifier: "en"))
        .environment(\.layoutDirection, .leftToRight)
}

#Preview("PIN pad — AR RTL") {
    KidsPinPad(title: Text("Enter the parent PIN"),
               footer: Text("The PIN can be changed or removed in Settings › Kids mode, on the grown-up side of the app, which opens once kids mode is off."),
               onSubmit: { _ in false }, onCancel: {})
        .environment(\.locale, Locale(identifier: "ar"))
        .environment(\.layoutDirection, .rightToLeft)
}
