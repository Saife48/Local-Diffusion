package com.example.local_diffusion

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.util.Base64
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.Data
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.coroutines.suspendCancellableCoroutine
import nz.mega.sdk.MegaApiAndroid
import nz.mega.sdk.MegaApiJava
import nz.mega.sdk.MegaError
import nz.mega.sdk.MegaNode
import nz.mega.sdk.MegaRequest
import nz.mega.sdk.MegaRequestListenerInterface
import nz.mega.sdk.MegaTransfer
import nz.mega.sdk.MegaTransferListenerInterface
import java.io.File
import java.util.UUID
import java.util.concurrent.CopyOnWriteArrayList
import kotlin.coroutines.resume

/**
 * Native MEGA integration boundary.
 *
 * MEGA handles file encryption and transfer. This class only handles account
 * authentication, encrypted session persistence, local queueing and the SDK
 * callback lifecycle. It never stores a password.
 */
object MegaCloudBackupManager {
    private const val PREFS = "pixel_edition_mega_settings"
    private const val SESSION_ALIAS = "pixel_edition_mega_session_v1"
    private const val META_APP_KEY = "com.saife48.localdiffusion.MEGA_APP_KEY"
    private const val USER_AGENT = "LocalDiffusionPixelEditionV2Experimental/CloudBackup"
    private const val REMOTE_NAME_PREFIX = "Pixel-Edition-V2-Experimental-"
    private const val UPLOAD_DIRECTORY = "mega_upload_queue"

    @Volatile private var api: MegaApiAndroid? = null
    @Volatile private var appKey: String = ""
    @Volatile private var signedIn = false
    @Volatile private var restoring = false
    @Volatile private var accountEmail: String? = null
    @Volatile private var lastError: String? = null
    private val lock = Any()
    private val restoreCallbacks = CopyOnWriteArrayList<(Boolean) -> Unit>()

    private fun preferences(context: Context) =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun initialize(context: Context) {
        if (api != null) return
        if (Build.VERSION.SDK_INT < 28) {
            lastError = "MEGA backup requires Android 9 or newer."
            return
        }
        synchronized(lock) {
            if (api != null) return
            val appContext = context.applicationContext
            val metadata = try {
                appContext.packageManager.getApplicationInfo(
                    appContext.packageName,
                    android.content.pm.PackageManager.GET_META_DATA
                ).metaData
            } catch (_: Exception) {
                null
            }
            appKey = metadata?.getString(META_APP_KEY)?.trim().orEmpty()
            if (appKey.isBlank()) {
                lastError = "MEGA app key is not configured in this build."
                return
            }

            val baseDirectory = File(appContext.filesDir, "mega_sdk_cache")
            if (!baseDirectory.exists()) baseDirectory.mkdirs()
            api = try {
                MegaApiAndroid(appKey, USER_AGENT, baseDirectory.absolutePath)
            } catch (error: Throwable) {
                lastError = "MEGA SDK could not initialize: ${error.message ?: "unknown error"}"
                null
            }
        }
        if (api != null && SessionVault.read(context) != null) {
            restoreSession(context) { }
        }
    }

    fun getState(context: Context): Map<String, Any?> {
        initialize(context)
        val prefs = preferences(context)
        val configured = appKey.isNotBlank() && api != null
        val hasStoredSession = SessionVault.read(context) != null
        if (configured && !signedIn && hasStoredSession && !restoring) {
            restoreSession(context) { }
        }
        return mapOf(
            "provider" to "MEGA",
            "configured" to configured,
            "signedIn" to signedIn,
            "restoringSession" to restoring,
            "email" to (accountEmail ?: prefs.getString("account_email", null)),
            "backupEnabled" to prefs.getBoolean("backup_enabled", false),
            "wifiOnly" to prefs.getBoolean("wifi_only", true),
            "allowMobileData" to prefs.getBoolean("allow_mobile_data", false),
            "status" to when {
                !configured -> lastError ?: "MEGA app key is not configured."
                restoring -> "Restoring encrypted MEGA session…"
                signedIn -> "Connected to MEGA."
                else -> lastError ?: "Not signed in."
            },
            "activeTransferBytes" to prefs.getLong("active_transfer_bytes", 0L),
            "activeTransferTotalBytes" to prefs.getLong("active_transfer_total", 0L),
            "lastUploadAt" to prefs.getLong("last_upload_at", 0L),
            "lastError" to lastError
        )
    }

    fun isBackupEnabled(context: Context): Boolean =
        preferences(context).getBoolean("backup_enabled", false)

    fun setBackupEnabled(context: Context, enabled: Boolean): Boolean {
        initialize(context)
        if (enabled && !signedIn && SessionVault.read(context) == null) return false
        preferences(context).edit().putBoolean("backup_enabled", enabled).apply()
        return true
    }

    fun setWifiOnly(context: Context, enabled: Boolean) {
        preferences(context).edit().putBoolean("wifi_only", enabled).apply()
    }

    fun setAllowMobileData(context: Context, enabled: Boolean) {
        preferences(context).edit().putBoolean("allow_mobile_data", enabled).apply()
    }

    fun login(
        context: Context,
        email: String,
        password: String,
        completion: (Boolean, String?) -> Unit
    ) {
        initialize(context)
        val client = api
        if (client == null) {
            completion(false, lastError ?: "MEGA SDK is unavailable.")
            return
        }
        if (restoring) {
            completion(false, "A saved session is currently being restored. Try again in a moment.")
            return
        }
        if (email.isBlank() || password.isBlank()) {
            completion(false, "Enter your MEGA email and password.")
            return
        }

        lastError = null
        client.login(email.trim(), password, requestListener { sdk, request, error ->
            if (request.type != MegaRequest.TYPE_LOGIN) return@requestListener
            if (error.errorCode != MegaError.API_OK) {
                lastError = error.errorString ?: "MEGA login failed."
                completion(false, lastError)
                return@requestListener
            }
            fetchNodesAndSaveSession(context, sdk, completion)
        })
    }

    private fun restoreSession(context: Context, completion: (Boolean) -> Unit) {
        val client = api
        val session = SessionVault.read(context)
        if (client == null || session.isNullOrBlank()) {
            completion(false)
            return
        }
        synchronized(lock) {
            if (signedIn) {
                completion(true)
                return
            }
            if (restoring) {
                restoreCallbacks.add(completion)
                return
            }
            restoring = true
            restoreCallbacks.add(completion)
        }

        client.fastLogin(session, requestListener { sdk, request, error ->
            if (request.type != MegaRequest.TYPE_LOGIN) return@requestListener
            if (error.errorCode != MegaError.API_OK) {
                SessionVault.clear(context)
                finishRestore(false, error.errorString ?: "Saved MEGA session expired.")
            } else {
                fetchNodesAndSaveSession(context, sdk) { ok, message ->
                    if (!ok) lastError = message
                    finishRestore(ok, message)
                }
            }
        })
    }

    private fun finishRestore(success: Boolean, message: String? = null) {
        val callbacks: List<(Boolean) -> Unit>
        synchronized(lock) {
            restoring = false
            signedIn = success
            if (!success && message != null) lastError = message
            callbacks = restoreCallbacks.toList()
            restoreCallbacks.clear()
        }
        callbacks.forEach { callback ->
            try { callback(success) } catch (_: Exception) { }
        }
    }

    private fun fetchNodesAndSaveSession(
        context: Context,
        sdk: MegaApiJava,
        completion: (Boolean, String?) -> Unit
    ) {
        sdk.fetchNodes(requestListener { api, request, error ->
            if (request.type != MegaRequest.TYPE_FETCH_NODES) return@requestListener
            if (error.errorCode != MegaError.API_OK) {
                completion(false, error.errorString ?: "Could not load your MEGA drive.")
                return@requestListener
            }
            val session = api.dumpSession()
            if (session.isNullOrBlank()) {
                completion(false, "MEGA did not return a resumable session.")
                return@requestListener
            }
            try {
                SessionVault.save(context, session)
                val email = api.myEmail
                accountEmail = email
                preferences(context).edit()
                    .putString("account_email", email)
                    .apply()
                signedIn = true
                lastError = null
                completion(true, null)
            } catch (errorSaving: Exception) {
                signedIn = false
                completion(false, "Could not securely save the MEGA session: ${errorSaving.message}")
            }
        })
    }

    fun logout(context: Context, completion: (Boolean, String?) -> Unit) {
        val client = api
        if (client == null) {
            SessionVault.clear(context)
            signedIn = false
            completion(true, null)
            return
        }
        client.logout(requestListener { _, request, error ->
            if (request.type != MegaRequest.TYPE_LOGOUT) return@requestListener
            SessionVault.clear(context)
            preferences(context).edit()
                .remove("account_email")
                .putBoolean("backup_enabled", false)
                .apply()
            signedIn = false
            accountEmail = null
            lastError = if (error.errorCode == MegaError.API_OK) null
                else error.errorString ?: "MEGA sign-out completed locally, but the server returned an error."
            completion(error.errorCode == MegaError.API_OK, lastError)
        })
    }

    fun enqueueImage(
        context: Context,
        bytes: ByteArray,
        remoteName: String,
        itemId: String
    ): Map<String, Any?> {
        initialize(context)
        val prefs = preferences(context)
        if (!prefs.getBoolean("backup_enabled", false)) {
            return mapOf("queued" to false, "reason" to "Cloud backup is off.")
        }
        if (!signedIn && SessionVault.read(context) == null) {
            return mapOf("queued" to false, "reason" to "Sign in to MEGA before uploading.")
        }
        if (bytes.isEmpty()) return mapOf("queued" to false, "reason" to "Image data is empty.")

        return try {
            val directory = File(context.cacheDir, UPLOAD_DIRECTORY)
            if (!directory.exists()) directory.mkdirs()
            val safeId = itemId.filter { it.isLetterOrDigit() || it == '-' || it == '_' }
                .take(80).ifBlank { UUID.randomUUID().toString() }
            val file = File(directory, "$safeId.png")
            file.writeBytes(bytes)

            val input = Data.Builder()
                .putString(MegaUploadWorker.KEY_PATH, file.absolutePath)
                .putString(MegaUploadWorker.KEY_NAME, remoteName.ifBlank { file.name })
                .putString(MegaUploadWorker.KEY_ID, safeId)
                .build()
            val constraints = Constraints.Builder()
                .setRequiredNetworkType(NetworkType.CONNECTED)
                .build()
            val request = OneTimeWorkRequestBuilder<MegaUploadWorker>()
                .setInputData(input)
                .setConstraints(constraints)
                .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, java.time.Duration.ofMinutes(1))
                .build()

            WorkManager.getInstance(context.applicationContext)
                .enqueueUniqueWork("mega-image-$safeId", ExistingWorkPolicy.KEEP, request)

            mapOf("queued" to true, "id" to safeId, "reason" to "Queued for encrypted MEGA upload.")
        } catch (error: Exception) {
            mapOf("queued" to false, "reason" to (error.message ?: "Could not queue image."))
        }
    }

    fun isNetworkAllowed(context: Context): Boolean {
        val prefs = preferences(context)
        val wifiOnly = prefs.getBoolean("wifi_only", true)
        val allowMobile = prefs.getBoolean("allow_mobile_data", false)
        val connectivity = context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val network = connectivity.activeNetwork ?: return false
        val capabilities = connectivity.getNetworkCapabilities(network) ?: return false
        val wifi = capabilities.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)
        val cellular = capabilities.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR)
        return wifi || (!wifiOnly && allowMobile && cellular)
    }

    suspend fun ensureSession(context: Context): Boolean {
        // WorkManager may start in a fresh process after Android has killed the UI.
        // Recreate the SDK client and restore the encrypted session in that case.
        initialize(context)
        if (signedIn) return true
        val deferred = CompletableDeferred<Boolean>()
        restoreSession(context) { result ->
            if (!deferred.isCompleted) deferred.complete(result)
        }
        return withTimeoutOrNull(90_000L) { deferred.await() } ?: false
    }

    suspend fun uploadFile(context: Context, path: String, remoteName: String): Boolean {
        if (!ensureSession(context)) {
            lastError = "MEGA session is unavailable. Sign in again to resume uploads."
            return false
        }
        val client = api ?: return false
        val file = File(path)
        if (!file.isFile || !file.canRead()) {
            lastError = "Queued image is no longer available."
            return false
        }
        val root: MegaNode = client.rootNode ?: run {
            lastError = "MEGA drive root is unavailable."
            return false
        }

        val deferred = CompletableDeferred<Boolean>()
        try {
            @Suppress("DEPRECATION")
            val isolatedRemoteName = REMOTE_NAME_PREFIX + remoteName.take(180)
            client.startUpload(
                file.absolutePath,
                root,
                isolatedRemoteName,
                file.lastModified() / 1000L,
                null,
                false,
                false,
                null,
                object : MegaTransferListenerInterface {
                    override fun onTransferStart(api: MegaApiJava, transfer: MegaTransfer) { }

                    override fun onTransferUpdate(api: MegaApiJava, transfer: MegaTransfer) {
                        preferences(context).edit()
                            .putLong("active_transfer_bytes", transfer.transferredBytes)
                            .putLong("active_transfer_total", transfer.totalBytes)
                            .apply()
                    }

                    override fun onTransferFinish(api: MegaApiJava, transfer: MegaTransfer, e: MegaError) {
                        if (!deferred.isCompleted) {
                            val success = e.errorCode == MegaError.API_OK
                            if (!success) {
                                lastError = e.errorString ?: "MEGA upload failed."
                            } else {
                                lastError = null
                            }
                            preferences(context).edit()
                                .remove("active_transfer_bytes")
                                .remove("active_transfer_total")
                                .apply()
                            if (success) {
                                preferences(context).edit()
                                    .putLong("last_upload_at", System.currentTimeMillis())
                                    .apply()
                            }
                            deferred.complete(success)
                        }
                    }

                    override fun onTransferTemporaryError(api: MegaApiJava, transfer: MegaTransfer, e: MegaError) { }

                    override fun onTransferData(api: MegaApiJava, transfer: MegaTransfer, buffer: ByteArray): Boolean = true

                    override fun onFolderTransferUpdate(
                        api: MegaApiJava,
                        transfer: MegaTransfer,
                        stage: Int,
                        folderCount: Long,
                        createdFolderCount: Long,
                        fileCount: Long,
                        currentFolder: String?,
                        currentFileLeafName: String?
                    ) { }
                }
            )
        } catch (error: Exception) {
            lastError = error.message ?: "MEGA could not start the upload."
            return false
        }
        return withTimeoutOrNull(30 * 60 * 1000L) { deferred.await() } ?: false
    }

    private fun requestListener(
        onFinish: (MegaApiJava, MegaRequest, MegaError) -> Unit
    ) = object : MegaRequestListenerInterface {
        override fun onRequestStart(api: MegaApiJava, request: MegaRequest) { }
        override fun onRequestUpdate(api: MegaApiJava, request: MegaRequest) { }
        override fun onRequestFinish(api: MegaApiJava, request: MegaRequest, e: MegaError) =
            onFinish(api, request, e)
        override fun onRequestTemporaryError(api: MegaApiJava, request: MegaRequest, e: MegaError) { }
    }

    private object SessionVault {
        private const val KEY_ALIAS = SESSION_ALIAS
        private const val KEY_VALUE = "encrypted_session"

        fun save(context: Context, session: String) {
            val cipher = javax.crypto.Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(javax.crypto.Cipher.ENCRYPT_MODE, getOrCreateKey())
            val encrypted = cipher.doFinal(session.toByteArray(Charsets.UTF_8))
            val packed = cipher.iv + encrypted
            MegaCloudBackupManager.preferences(context).edit()
                .putString(KEY_VALUE, Base64.encodeToString(packed, Base64.NO_WRAP))
                .apply()
        }

        fun read(context: Context): String? {
            val encoded = MegaCloudBackupManager.preferences(context).getString(KEY_VALUE, null) ?: return null
            return try {
                val packed = Base64.decode(encoded, Base64.NO_WRAP)
                if (packed.size <= 12) return null
                val iv = packed.copyOfRange(0, 12)
                val encrypted = packed.copyOfRange(12, packed.size)
                val cipher = javax.crypto.Cipher.getInstance("AES/GCM/NoPadding")
                cipher.init(
                    javax.crypto.Cipher.DECRYPT_MODE,
                    getOrCreateKey(),
                    javax.crypto.spec.GCMParameterSpec(128, iv)
                )
                String(cipher.doFinal(encrypted), Charsets.UTF_8)
            } catch (_: Exception) {
                clear(context)
                null
            }
        }

        fun clear(context: Context) {
            MegaCloudBackupManager.preferences(context).edit().remove(KEY_VALUE).apply()
            try {
                val store = java.security.KeyStore.getInstance("AndroidKeyStore")
                store.load(null)
                store.deleteEntry(KEY_ALIAS)
            } catch (_: Exception) { }
        }

        private fun getOrCreateKey(): java.security.Key {
            val store = java.security.KeyStore.getInstance("AndroidKeyStore")
            store.load(null)
            val existing = store.getKey(KEY_ALIAS, null)
            if (existing != null) return existing
            val generator = javax.crypto.KeyGenerator.getInstance(
                android.security.keystore.KeyProperties.KEY_ALGORITHM_AES,
                "AndroidKeyStore"
            )
            generator.init(
                android.security.keystore.KeyGenParameterSpec.Builder(
                    KEY_ALIAS,
                    android.security.keystore.KeyProperties.PURPOSE_ENCRYPT or
                        android.security.keystore.KeyProperties.PURPOSE_DECRYPT
                )
                    .setBlockModes(android.security.keystore.KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(android.security.keystore.KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(256)
                    .setRandomizedEncryptionRequired(true)
                    .build()
            )
            return generator.generateKey()
        }
    }
}
