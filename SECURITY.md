# Security

## Report a problem

Please report security and privacy problems **privately**: on GitHub, open the *Security* tab of this repository and choose *Report a vulnerability*. Don't open a public issue for them.

Say what you did, what happened, and which version of Overgloss and macOS you use. **Don't include screenshots or text from your own screen**; make up an example that shows the same problem.

You will get an answer as soon as someone can look at it. This is a small project without a fixed response time.

## Which versions get fixes

Only the newest release.

## What counts

- Text or pictures from the screen leaving the Mac, or being written to a file or a log
- Any network connection made by the app
- Another app using Overgloss to see the screen
- Text on the screen that makes Overgloss do something other than show a translation

## Known limits

- Overgloss is signed with our own certificate and is not notarized by Apple, so macOS warns before the first start. Building it from source avoids that.
- Any app with the Screen Recording permission can see the translations, as it can see everything else on the screen.
