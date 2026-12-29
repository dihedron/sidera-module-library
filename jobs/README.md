# Jobs

Commands that a host runs at set times, for your own courses: [`jobs.star`](jobs.star). With systemd a job is a timer, and elsewhere a line in a crontab.

```python
load("@git//github.com/dihedron/sidera-module-library:jobs/jobs.star@v0.15.0", "job", "no_job")

job(h, "backup", ["/usr/local/bin/backup", "--all"], at = "30 2 * * *", user = "backup")
no_job(h, "old-backup")
```

The host runs the job by itself. To apply a course at set times, use a schedule of `sidera serve` instead.

## Tests

`sidera course test jobs`

## Manual

The module's manual, [`manual.adoc`](manual.adoc), holds every function. Each release of the library attaches it as a PDF.
