package app.openfy.android.playback

import app.openfy.android.provider.ProviderException

internal enum class RecoveryAction { Skip, Limit, End, Offline, Retry, NetworkStopped }

internal data class RecoveryNotice(
    val mediaId: String,
    val action: RecoveryAction,
    val number: Int = 0,
)

internal fun ProviderException.isTrackRestriction(): Boolean {
    if (accessReason == "HUMAN_CHECK" || accessReason == "SIGN_IN") return false
    return when (code) {
        "INVALID_ID", "UNSUPPORTED_FORMAT" -> true
        "UNAVAILABLE" -> availability == "UNPLAYABLE" || availability == "AGE_CHECK_REQUIRED" ||
            (availability == "LOGIN_REQUIRED" && accessReason in setOf("AGE_CHECK", "PRIVATE", "MEMBERS_ONLY"))
        else -> false
    }
}

/** Main-thread state for one playback queue. The deck already contains the shuffled order.
 *  Reference of queue-recovery.ts and QueueRecovery.cs, pinned by queue-recovery-contract.json. */
internal class QueueRecovery {
    companion object {
        const val SKIP_DELAY_MS = 750L
        const val CONFIRM_MS = 3000L
        const val MAX_RESTRICTIONS = 3
        val RETRY_DELAYS_MS = listOf(1000L, 2000L)
    }

    private val failed = mutableSetOf<String>()
    private var consecutive = 0
    private var retries = 0
    val needsConfirmation get() = consecutive > 0 || retries > 0

    fun newQueue() {
        failed.clear()
        confirmed()
    }

    fun changedItem() { retries = 0 }

    fun confirmed() {
        consecutive = 0
        retries = 0
    }

    fun transport(id: String, online: Boolean): RecoveryNotice {
        if (!online) return RecoveryNotice(id, RecoveryAction.Offline)
        if (retries >= RETRY_DELAYS_MS.size) return RecoveryNotice(id, RecoveryAction.NetworkStopped)
        return RecoveryNotice(id, RecoveryAction.Retry, ++retries)
    }

    fun restricted(id: String, hasNext: Boolean): RecoveryNotice {
        failed.add(id)
        consecutive++
        val action = when {
            consecutive >= MAX_RESTRICTIONS -> RecoveryAction.Limit
            !hasNext -> RecoveryAction.End
            else -> RecoveryAction.Skip
        }
        return RecoveryNotice(id, action, consecutive)
    }

    // Never wrap a failed lookup, even with repeat-all enabled, or override repeat-one.
    fun nextIndex(index: Int, size: Int, repeatOne: Boolean, idAt: (Int) -> String): Int? {
        if (repeatOne || index !in 0 until size) return null
        val current = idAt(index)
        return (index + 1 until size).firstOrNull { idAt(it) != current && idAt(it) !in failed }
    }
}
