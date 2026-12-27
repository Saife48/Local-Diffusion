package com.example.local_diffusion

import android.content.Context
import androidx.work.CoroutineWorker
import androidx.work.WorkerParameters
import java.io.File

/**
 * Uploads one already-encrypted-by-the-provider image.
 * Wi-Fi/data preferences are checked again immediately before transfer.
 */
class MegaUploadWorker(
    appContext: Context,
    params: WorkerParameters
) : CoroutineWorker(appContext, params) {

    override suspend fun doWork(): Result {
        val path = inputData.getString(KEY_PATH) ?: return Result.failure()
        val remoteName = inputData.getString(KEY_NAME) ?: File(path).name
        val file = File(path)

        if (!MegaCloudBackupManager.isBackupEnabled(applicationContext)) {
            try { file.delete() } catch (_: Exception) { }
            return Result.success()
        }
        if (!file.isFile || !file.canRead()) return Result.failure()
        if (!MegaCloudBackupManager.isNetworkAllowed(applicationContext)) {
            return Result.retry()
        }

        val uploaded = MegaCloudBackupManager.uploadFile(
            applicationContext,
            file.absolutePath,
            remoteName
        )
        if (!uploaded) {
            if (runAttemptCount >= 8) {
                try { file.delete() } catch (_: Exception) { }
                return Result.failure()
            }
            return Result.retry()
        }

        // Remove the temporary upload copy only after the SDK confirms success.
        try { file.delete() } catch (_: Exception) { }
        return Result.success()
    }

    companion object {
        const val KEY_PATH = "mega_upload_path"
        const val KEY_NAME = "mega_upload_name"
        const val KEY_ID = "mega_upload_id"
    }
}
