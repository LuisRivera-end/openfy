// Prints the XCTest summary (xcresulttool JSON on stdin) and adds it to the job summary.
import { appendFileSync, readFileSync } from 'node:fs'

const summary = JSON.parse(readFileSync(0, 'utf8'))
const line = `Pruebas: ${summary.passedTests} correctas, ${summary.failedTests} fallidas, ${summary.skippedTests} omitidas (${summary.totalTestCount} en total)`
console.log(line)
if (process.env.GITHUB_STEP_SUMMARY) appendFileSync(process.env.GITHUB_STEP_SUMMARY, line + '\n')
for (const failure of summary.testFailures || []) {
  console.log(`::error::${failure.testIdentifierString || failure.testName}: ${failure.failureText}`)
}
