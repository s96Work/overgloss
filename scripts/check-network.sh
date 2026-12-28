#!/bin/bash
# Fails when network code exists outside Sources/Egress.
#
#   scripts/check-network.sh                      checks the source
#   scripts/check-network.sh dist/Overgloss.app   also checks the built app (macOS)
set -euo pipefail
cd "$(dirname "$0")/.."
failed=0

# Network calls, and everything that can load an address, start another program or look a class up by name.
# The sandbox is what really stops the app; this finds a mistake before it gets that far.
names='URLSession|URLRequest|URLProtocol|NSURLConnection|NWConnection|NWListener|NWBrowser|NWEndpoint|NetworkConnection'
names+='|NetworkListener|WKWebView|WebView|WebPage|AsyncImage|CFNetwork|CFSocket|CFStream|CFHTTP|CFReadStream|CFWriteStream'
names+='|SCNetwork|getaddrinfo|nw_[a-z_]+|NSURLDownload|dlopen|dlsym|NSClassFromString|objc_getClass|sys/socket|netdb|netinet'
names+='|\b(socket|connect|sendto|sendmsg)[[:space:]]*\(|NetService|MCSession|CKContainer|CloudKit|NSUbiquitous|NSUserActivity'
names+='|NSSharingService|NSAppleScript|NSUserScriptTask|\bProcess\(\)|NSTask|posix_spawn|popen|AVPlayer|AVAsset|AVURLAsset'
names+='|getStreamsTo|(InputStream|OutputStream|CGDataProvider)\(url|WithURL\(|byReferencing|resourceBytes|[uU][rR][lL]\)?\.lines'
names+='|contentsOf(URL)?[[:space:]]*:|import +(Network|WebKit|CFNetwork|Darwin)\b|NSWorkspace\.shared\.open\(|openURL|\bLink\('
# Adding to a list is not loading an address.
harmless='s/\.(append|insert)\(contentsOf://g'
# The only addresses the app opens in the browser or in System Settings. All are fixed, and the user clicks to open them.
allowed='^(Sources/OverglossMac/ScreenCaptureService\.swift:[0-9]+: *if let url = URL\(string: address\) \{ NSWorkspace\.shared\.open\(url\) \}'
allowed+='|Sources/OverglossApp/SettingsView\.swift:[0-9]+: *LabeledContent\(tr\("Source code"\)\) \{ Link\("github\.com/s96Work/overgloss", destination: source\) \}'
allowed+='|Sources/OverglossApp/ProblemReportView\.swift:[0-9]+: *Link\(tr\("New Issue on GitHub"\), destination: page\)'
allowed+='|Sources/OverglossApp/CloudViews\.swift:[0-9]+: *Link\(title, destination: page\))$'
if found="$(grep -rnI '' Sources | grep -v '^Sources/Egress/' | sed -E "$harmless" | grep -E "$names" | grep -vE "$allowed")"; then
  echo "Network code outside Sources/Egress:" >&2
  echo "$found" >&2
  failed=1
fi

# The only places the app may know. The first two are the fixed list for downloads in Sources/Egress/EgressPolicy.swift,
# the third is for the two links in the About page: the source code, and the page for a new issue. The cloud engine's host may stand only in its own file, and so may the two
# links for people who want to turn it on.
hosts='[^:]+:[0-9]+:https://(huggingface\.co|raw\.githubusercontent\.com|github\.com)'
hosts+='|Sources/Egress/CloudGateway\.swift:[0-9]+:https://api\.anthropic\.com'
hosts+='|Sources/OverglossApp/CloudViews\.swift:[0-9]+:https://platform\.claude\.com'
if found="$(grep -rnIoE '\b(https?|wss?|ftp)://[A-Za-z0-9.-]+' Sources | grep -vE "^($hosts)$")"; then
  echo "Addresses that aren't on the list:" >&2
  echo "$found" >&2
  failed=1
fi

# Text leaves the Mac through this one type. Only the cloud engine's bridge may use it.
if found="$(grep -rnIE '\bCloudGateway\b' Sources | grep -vE '^Sources/(Egress/|OverglossApp/CloudAccess\.swift:)')"; then
  echo "The way to the cloud engine is used outside Sources/OverglossApp/CloudAccess.swift:" >&2
  echo "$found" >&2
  failed=1
fi

if [ $# -gt 0 ]; then
  app="$1"
  helper="$app/Contents/XPCServices/app.overgloss.mac.helper.xpc"
  symbols='OBJC_CLASS_\$_(NSURLConnection|WKWebView|NSTask|NSAppleScript)|nw_[a-z_]+|CFSocket|CFHTTP|CFStreamCreatePairWithSocket'
  symbols+='|CFReadStreamCreateForHTTP|socket$|connect$|getaddrinfo$|curl_'
  # What Sources/Egress needs. The source check above keeps it in there.
  downloads='OBJC_CLASS_\$_(NSURLSession|NSMutableURLRequest|NSURLRequest)|URLSession|URLRequest'
  count=0
  while IFS= read -r binary; do
    file -b "$binary" | grep -q Mach-O || continue
    count=$((count + 1))
    # The system frameworks we link to directly. URLSession lives in CFNetwork, so the app has that one.
    libraries='Network|WebKit|libcurl[^/]*|libnetwork[^/]*'
    [ "$binary" = "$app/Contents/MacOS/Overgloss" ] || libraries+='|CFNetwork'
    if found="$(otool -L "$binary" | grep -E "/($libraries)( |\.|$)")"; then
      echo "$binary links to a network library:" >&2
      echo "$found" >&2
      failed=1
    fi
    forbidden="_($symbols)|4DataV10contentsOf"
    [ "$binary" = "$app/Contents/MacOS/Overgloss" ] || forbidden+="|$downloads"
    if found="$(nm -u "$binary" 2>/dev/null | grep -E "$forbidden")"; then
      echo "$binary uses network calls:" >&2
      echo "$found" >&2
      failed=1
    fi
  done < <(find "$app" -type f)
  [ "$count" = 2 ] || { echo "Expected two programs in $app, the app and its helper. Found $count." >&2; failed=1; }

  # Read it all first: with pipefail, "grep -q" leaving early would look like "not found".
  rights() { codesign -d --entitlements - --xml "$1" 2>/dev/null || true; }
  app_rights="$(rights "$app")" helper_rights="$(rights "$helper")"
  for name in app helper; do
    [ "$name" = app ] && list="$app_rights" || list="$helper_rights"
    grep -q 'com.apple.security.app-sandbox' <<< "$list" || { echo "The $name is not sandboxed." >&2; failed=1; }
    grep -q 'com.apple.security.network.server' <<< "$list" && { echo "The $name may accept connections." >&2; failed=1; }
  done
  # The helper reads text from the screen, so it must not be able to send anything.
  if grep -q 'com.apple.security.network' <<< "$helper_rights"; then
    echo "The helper may use the network, by its entitlements." >&2
    failed=1
  fi
fi

[ $failed = 0 ] && echo "No network code outside Sources/Egress."
exit $failed
