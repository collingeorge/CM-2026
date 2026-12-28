# Privacy policy

Effective 30 November 2026. Updated 28 December 2026.

This policy covers collinbgeorge.com, the Smart NOA simulator at collinbgeorge.com/simulator, the MCAT study app at mcat.collinbgeorge.com, and the author's public GitHub repositories. They are run by Collin B. George as independent student learning projects.

**In short:**
- The website and the simulator collect nothing about you.
- The MCAT app stores study progress online only if you create an optional account. It also counts page opens, without your IP address, a cookie or your account.
- There are no ads, no analytics scripts, no tracking cookies, and your information is never sold.

## The website (collinbgeorge.com)

- **No accounts, forms, analytics or advertising.** The site is a set of static pages. It sets no tracking or advertising cookies.
- **Hosting and security.** The site is served by Cloudflare. As with any website, Cloudflare processes each request in order to deliver the page and protect the site: your IP address, the page requested, your browser's user-agent and the time.
  - Cloudflare's automated bot protection may run a small script in your browser and may set a strictly necessary security cookie.
  - Cloudflare handles this data under the [Cloudflare Privacy Policy](https://www.cloudflare.com/privacypolicy/). The author does not use it to identify visitors.
- **Search** on the site runs in your browser against a file downloaded from the site. Your search terms are not sent anywhere.
- **External links** to GitHub, social media, publishers and other sites take you to services with their own privacy policies.

## The Smart NOA simulator

- **The simulator runs entirely in your browser and sends no case, patient or usage data anywhere.**
  - It only downloads its own files from collinbgeorge.com.
  - It does not use cookies or browser storage.
- **Case files and debrief PDFs** that you import or export stay on your device. Use fictional patient information only.

## The MCAT study app (mcat.collinbgeorge.com)

- **Guest use:** progress is stored only in your browser.
- **Optional accounts** use Supabase:
  - Supabase Auth handles sign-in with your email address and password.
  - Your synced study progress is stored with Supabase.
  - Study data never contains your password.
- **Breached-password check:** when you create an account, set a new password, and once after each sign-in, the app sends the first 5 characters of your password's SHA-1 hash to HaveIBeenPwned (`api.pwnedpasswords.com`, served by Cloudflare) to check for known breaches. Your password and its full hash never leave your device, and nothing else is sent.
- **Hosting:** the app is hosted on GitHub Pages behind Cloudflare. Both may keep standard request logs, such as your IP address and the page requested, under the [GitHub Privacy Statement](https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement) and the [Cloudflare Privacy Policy](https://www.cloudflare.com/privacypolicy/).
- **Page counts:** the app's server counts how often its pages are opened, so the author can see how much the app is used.
  - Each count holds the date, the page, the country, the type of device, the browser family, the site you came from if it was a different one, and whether you arrived from outside the app.
  - It does not hold your IP address, your account or your browser's full user-agent. It uses no cookie and no script on the page.
  - Counts are stored with Cloudflare for about 90 days, then deleted.
- **Deleting your data:**
  - Signed-in users can choose **Delete my account and cloud data** in the account panel. This permanently removes the account, its synced progress and this device's copy.
  - **Reset all progress** clears your progress.
  - Clearing browser storage alone does not remove cloud data.
- **"Report a problem"** opens a **public** GitHub issue. Never include passwords or private information there.

## Email and GitHub

- If you email the author, your message and address are kept only as long as needed to reply and keep a record of the conversation. They are not shared or added to any mailing list.
- Issues, comments and pull requests on GitHub are public and are governed by GitHub's terms.

## What the author does not do

- Sell, rent or trade personal information.
- Use advertising, third-party analytics or cross-site tracking.
- Build profiles of visitors.

## Children

The site and apps are not directed at children under 13, and the author does not knowingly collect information from them.

## Your choices and rights

- You can delete MCAT app data yourself as described above.
- For anything else, including a request to see or delete information connected to you, use the [contact details](ABOUT.md#contact). Depending on where you live, you may have further rights under local privacy law.

## Changes

- This policy may be updated when the site or apps change. The effective date above shows the current version, and the change history is public in the CM-2026 GitHub repository.

## Contact

See the [contact details](ABOUT.md#contact).

See also: [Terms of use](TERMS.md) · [Licensing](LICENSING.md) · [Disclaimer](DISCLAIMER.md)
