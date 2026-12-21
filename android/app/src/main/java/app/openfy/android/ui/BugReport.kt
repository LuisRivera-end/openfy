package app.openfy.android.ui

import java.net.URLEncoder

internal const val BugReportAddress = "leliezerrivera@gmail.com"

internal fun bugReportUrl(version: String, build: Int, strings: OpenfyStrings): String {
    fun encode(text: String) = URLEncoder.encode(text, "UTF-8").replace("+", "%20")
    val subject = "[Openfy · Android] " + strings.t("settings.bugReport.title")
    val questions = strings.t("settings.bugReport.questions").replace("\n", "\r\n")
    val body = "Android · Openfy $version ($build)\r\n\r\n$questions"
    return "mailto:$BugReportAddress?subject=${encode(subject)}&body=${encode(body)}"
}
