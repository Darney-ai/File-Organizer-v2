// Appends one line per finished test to the file named by FO_PROGRESS_LOG (opened and closed each time, so the
// write time moves and a watcher can see the run is alive). Used as --reporter=./support/progress-reporter.js,list
const fs = require('fs');
class ProgressReporter {
  line(text) { const f = process.env.FO_PROGRESS_LOG; if (f) try { fs.appendFileSync(f, new Date().toISOString() + ' ' + text + '\n'); } catch (_) {} }
  onBegin(config, suite) { this.line('begin: ' + suite.allTests().length + ' tests'); }
  onTestEnd(test, result) { this.line(result.status + ' ' + test.parent.project().name + ' ' + test.titlePath().slice(2).join(' > ') + ' (' + Math.round(result.duration / 1000) + ' s)'); }
  onEnd(result) { this.line('end: ' + result.status); }
}
module.exports = ProgressReporter;
