package io.github.alexnguyen96.cadence

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.os.Build
import com.ryanheise.audioservice.AudioServicePlugin

/** Looks for new episodes now and then, also while Cadence is closed. */
class LookJob : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        // The engine the player and the screens use, or a new one, which looks
        // for new episodes as it starts.
        val engine = AudioServicePlugin.getFlutterEngine(this)
        CadenceSystem.on(engine).refresh { jobFinished(params, false) }
        return true
    }

    /** Out of time. There will be another. */
    override fun onStopJob(params: JobParameters): Boolean = false

    companion object {
        private const val ID = 1717
        private const val HOUR = 60 * 60 * 1000L

        fun schedule(context: Context) {
            val jobs = context.getSystemService(JobScheduler::class.java)
            if (jobs.allPendingJobs.any { it.id == ID }) return
            val job = JobInfo.Builder(ID, ComponentName(context, LookJob::class.java))
                .setPeriodic(HOUR)
                .setPersisted(true)
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
            if (Build.VERSION.SDK_INT >= 26) job.setRequiresBatteryNotLow(true)
            jobs.schedule(job.build())
        }
    }
}
