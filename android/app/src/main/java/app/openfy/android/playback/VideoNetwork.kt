package app.openfy.android.playback

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import androidx.core.content.ContextCompat
import app.openfy.android.OpenfyApplication
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.flow.distinctUntilChanged

/** Data Saver restricts only metered networks, so Wi-Fi streams normally while it is on. */
internal fun videoNetwork(app: OpenfyApplication): VideoNetwork {
    if (app.isDebuggable && app.qaUnmetered) return VideoNetwork.Unmetered
    val connectivity = app.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return VideoNetwork.Unmetered
    if (!connectivity.isActiveNetworkMetered) return VideoNetwork.Unmetered
    return if (connectivity.restrictBackgroundStatus == ConnectivityManager.RESTRICT_BACKGROUND_STATUS_ENABLED) VideoNetwork.Saver
    else VideoNetwork.Metered
}

internal fun videoNetworkChanges(app: OpenfyApplication) = callbackFlow {
    val connectivity = app.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
    fun refresh() { trySend(videoNetwork(app)) }
    val callback = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) = refresh()
        override fun onCapabilitiesChanged(network: Network, capabilities: NetworkCapabilities) = refresh()
    }
    val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) = refresh()
    }
    connectivity.registerDefaultNetworkCallback(callback)
    ContextCompat.registerReceiver(app, receiver, IntentFilter(ConnectivityManager.ACTION_RESTRICT_BACKGROUND_CHANGED), ContextCompat.RECEIVER_NOT_EXPORTED)
    refresh()
    awaitClose {
        connectivity.unregisterNetworkCallback(callback)
        app.unregisterReceiver(receiver)
    }
}.distinctUntilChanged()
