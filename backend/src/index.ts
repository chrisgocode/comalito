import { app } from './app'
import type { Env, Job } from './env'
import { cleanUp, requeueStuckJobs, runJob } from './jobs'

const DAILY_CLEANUP_HOUR = 9

export default {
  fetch: app.fetch,

  async queue(batch, env) {
    for (const message of batch.messages) {
      try {
        await runJob(env, message.body)
        message.ack()
      } catch (error) {
        console.error(`Job ${message.body.type} failed on attempt ${message.attempts}`, error)
        message.retry({ delaySeconds: Math.min(30 * 2 ** message.attempts, 3600) })
      }
    }
  },

  async scheduled(event, env) {
    await requeueStuckJobs(env, event.scheduledTime)
    const time = new Date(event.scheduledTime)
    if (time.getUTCHours() === DAILY_CLEANUP_HOUR && time.getUTCMinutes() < 10) {
      await cleanUp(env, event.scheduledTime)
    }
  },
} satisfies ExportedHandler<Env, Job>
