package com.thisisnsh.cuecard.android

import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.core.content.IntentCompat
import androidx.lifecycle.lifecycleScope
import com.thisisnsh.cuecard.android.models.ScriptFile
import com.thisisnsh.cuecard.android.models.SharedInbox
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * Takes text and files from the share sheet of other apps, and opens CueCard
 * to add them. It shows nothing itself, and it's separate from `MainActivity`
 * so sharing never opens a second CueCard inside the other app.
 */
class ShareActivity : ComponentActivity() {

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()?.takeIf { it.isNotBlank() }
        val title = intent.getStringExtra(Intent.EXTRA_SUBJECT) ?: intent.getStringExtra(Intent.EXTRA_TITLE)
        // Only what another app provides, never a path of CueCard's own.
        val files = sharedFiles(intent).filter { it.scheme == ContentResolver.SCHEME_CONTENT }

        lifecycleScope.launch {
            val added = withContext(Dispatchers.IO) {
                val results = if (files.isEmpty()) {
                    listOfNotNull(text).map { runCatching { SharedInbox.add(this@ShareActivity, it, title) } }
                } else {
                    files.map { uri ->
                        runCatching {
                            val stream = contentResolver.openInputStream(uri) ?: error("Could not open the shared file")
                            stream.use { SharedInbox.add(this@ShareActivity, ScriptFile.displayName(this@ShareActivity, uri), it) }
                        }
                    }
                }
                results.isNotEmpty() && results.all { it.isSuccess }
            }
            if (!added) Toast.makeText(this@ShareActivity, R.string.share_not_added, Toast.LENGTH_LONG).show()
            startActivity(
                Intent(this@ShareActivity, MainActivity::class.java)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            )
            finish()
        }
    }

    private fun sharedFiles(intent: Intent): List<Uri> = when (intent.action) {
        Intent.ACTION_SEND ->
            listOfNotNull(IntentCompat.getParcelableExtra(intent, Intent.EXTRA_STREAM, Uri::class.java))
        Intent.ACTION_SEND_MULTIPLE ->
            IntentCompat.getParcelableArrayListExtra(intent, Intent.EXTRA_STREAM, Uri::class.java).orEmpty()
        else -> emptyList()
    }
}
