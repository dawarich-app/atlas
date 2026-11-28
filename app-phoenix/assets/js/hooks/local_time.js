export default {
  mounted() { this.format() },
  updated() { this.format() },
  format() {
    const date = new Date(this.el.dateTime)
    if (Number.isNaN(date.getTime())) return
    const options = this.el.dataset.compact === "true"
      ? {hour: "2-digit", minute: "2-digit", timeZoneName: "short"}
      : {dateStyle: "medium", timeStyle: "short"}
    // The page's language, not the browser's: the interface is in English, so are its dates.
    const locale = document.documentElement.lang || undefined
    this.el.textContent = new Intl.DateTimeFormat(locale, options).format(date)
    this.el.title = new Intl.DateTimeFormat(locale, {dateStyle: "full", timeStyle: "long"}).format(date)
  }
}
