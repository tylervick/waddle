# Support page

Waddle's help, contact and privacy page, for <https://waddle.page>. One HTML
file and three images in `public/`, served by Cloudflare as static files. No
script, no build step, no dependencies of its own.

**Merging publishes nothing.** The page goes live only when the owner runs
`.github/workflows/deploy-support-page.yml`.

## Changing it

Open `public/index.html` in a browser to see it, then run the tests:

```
cd Server/support-page && node --test
```

They hold the page to the files its statements rest on: the contact address
to the app's `FeedbackMail.recipient`, the days a crash report is kept to the
receiver's `REPORT_RETENTION_DAYS`, where testers' feedback goes to
`testflight-feedback.yml`, and "no cookies or analytics" to
`public/_headers` and `wrangler.jsonc`. The rest is prose no test reads, so a
change to what the app or the receiver sends or keeps needs a look at this
page and at `PRIVACY.md` together. Move the "Last updated" date with it.

`public/_headers` matters more than it looks. Cloudflare can add its Web
Analytics script to a proxied page, and by default it replaces email
addresses with a scripted link. `no-transform` stops both.

The wall, the pool and the wordmark are cut from the app's own assets
(`BackdropBRICK9`, `BackdropNUKAGE1`, `Design/waddle-wordmark.png`), which
come from Freedoom; the footer carries the credit.

## Deploying

Before the first run:

1. The receiver keeps reports for 30 days (pull request 762 is merged) and
   testers' feedback goes to a private repository (pull request 764 is
   merged). The deploy refuses to run otherwise.
2. The environment `crash-report-receiver` and its two secrets exist: steps
   4 to 6 of `Server/crash-report-receiver/README.md`. The same Cloudflare
   token serves both.
3. `waddle.page` has no DNS record of its own. The deploy creates it, with
   the certificate.

Then Actions › Deploy support page › Run workflow › `main`, and check
<https://waddle.page>: the email address reads as an address, and the page's
source holds no `<script>`.

After that, `PRIVACY.md` and the two App Store links
(`docs/app-store/metadata.md` §6) can point here.
