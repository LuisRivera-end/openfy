package app.openfy.android

import app.openfy.android.playback.*
import app.openfy.android.provider.ProviderException
import org.junit.Assert.*
import org.junit.Test
import java.io.IOException
import java.net.SocketTimeoutException

class QueueRecoveryTest {
    @Test fun onlyTrackSpecificRestrictionsMayAdvance() {
        fun denied(status: String, reason: String?) =
            ProviderException("UNAVAILABLE", "fixture", 422, status, reason).isTrackRestriction()
        for (reason in listOf("PRIVATE", "AGE_CHECK", "MEMBERS_ONLY")) assertTrue(denied("LOGIN_REQUIRED", reason))
        for (reason in listOf(null, "HUMAN_CHECK", "SIGN_IN", "OTHER")) assertFalse(denied("LOGIN_REQUIRED", reason))
        assertTrue(denied("UNPLAYABLE", "OTHER"))
        assertTrue(denied("AGE_CHECK_REQUIRED", null))
        assertFalse(denied("UNPLAYABLE", "HUMAN_CHECK"))
        assertFalse(denied("UNKNOWN", "OTHER"))
    }

    @Test fun repeatedIdsShuffleAndRepeatCannotLoop() {
        val policy = QueueRecovery()
        val ids = listOf("b", "c", "b", "a", "d")
        fun next(i: Int, one: Boolean = false) = policy.nextIndex(i, ids.size, one, ids::get)
        assertNull(next(0, true))
        assertEquals(1, next(0))
        assertEquals(RecoveryAction.Skip, policy.restricted("b", true).action)
        policy.changedItem()
        assertEquals(3, next(1))
        assertEquals(RecoveryAction.Skip, policy.restricted("c", true).action)
        policy.changedItem()
        assertEquals(RecoveryAction.Limit, policy.restricted("a", true).action)
        assertNull(next(4))
        policy.confirmed()
        assertEquals(1, policy.restricted("d", false).number)
        assertNull(next(1))
        policy.newQueue()
        assertEquals(2, next(1))
        assertEquals(RecoveryAction.End, policy.restricted("d", false).action)
    }

    @Test fun transientErrorsHaveTwoRetriesAndOfflineNeverSpins() {
        val policy = QueueRecovery()
        assertTrue(isAudioTransportError(IOException("io", SocketTimeoutException())))
        assertFalse(isAudioTransportError(ProviderException("UNAVAILABLE", "login", 422, "LOGIN_REQUIRED")))
        assertEquals(RecoveryAction.Offline, policy.transport("a", false).action)
        for (n in 1..2) assertEquals(RecoveryNotice("a", RecoveryAction.Retry, n), policy.transport("a", true))
        assertEquals(RecoveryAction.NetworkStopped, policy.transport("a", true).action)
        policy.confirmed()
        assertEquals(1, policy.transport("a", true).number)
    }
}
