import Foundation

/// Hands sounds and notifications to macOS and goes on at once (`A27`).
///
/// A sound lasts, and macOS asks for the permission to notify until somebody answers: neither may hold up the next quote. The
/// store starts an effect here and never waits for it. What has nothing to wait for is done when the call returns.
@MainActor
final class SystemEffectsDesk {
    private let effects: SystemEffects
    private var messages: [@MainActor () async -> Void] = []
    private var isSendingMessages = false
    private var offeredButtons: [NoticeButtonSet] = []

    init(effects: SystemEffects) {
        self.effects = effects
    }

    /// Every sound begins at once. Whether it may lie over one that still plays is decided where it is played (`SoundPlaybackGate`).
    func play(_ cue: KeelSoundCue) {
        Task.immediate { [effects] in await effects.sound.play(cue) }
    }

    /// The number in the Dock does not wait for the question of macOS.
    func setBadgeCount(_ count: Int) {
        Task.immediate { [effects] in await effects.notifier.setBadgeCount(count) }
    }

    /// The buttons are there before the first notice that has them. They change with the language only.
    func offerButtons(_ sets: [NoticeButtonSet]) {
        guard sets != offeredButtons else { return }
        offeredButtons = sets
        notify { await $0.offerButtons(sets) }
    }

    /// Notifications go out, and are taken back, in the order in which this was called.
    func notify(_ message: @escaping @MainActor (any UserNotifier) async -> Void) {
        messages.append { [effects] in await message(effects.notifier) }
        guard !isSendingMessages else { return }
        isSendingMessages = true
        Task.immediate {
            while !messages.isEmpty {
                await messages.removeFirst()()
            }
            isSendingMessages = false
        }
    }
}
