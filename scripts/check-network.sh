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
# The only two addresses the app opens. Both are fixed, and the user clicks to open them.
allowed='^(Sources/OverglossMac/ScreenCaptureService\.swift:[0-9]+: *if let url = URL\(string: address\) \{ NSWorkspace\.shared\.open\(url\) \}'
allowed+='|Sources/OverglossApp/SettingsView\.swift:[0-9]+: *LabeledContent\("Source code"\) \{ Link\("github\.com/s96Work/overgloss", destination: source\) \})$'
if found="$(grep -rnI '' Sources | grep -v '^Sources/Egress/' | sed -E "$harmless" | grep -E "$names" | grep -vE "$allowed")"; then
  echo "Network code outside Sources/Egress:" >&2
  echo "$found" >&2
  failed=1
fi

if [ $# -gt 0 ]; then
  app="$1"
  while IFS= read -r binary; do
    file -b "$binary" | grep -q Mach-O || continue
    # The system frameworks we link to directly.
    if found="$(otool -L "$binary" | grep -E '/(Network|CFNetwork|WebKit|libcurl[^/]*|libnetwork[^/]*)( |\.|$)')"; then
      echo "$binary links to a network library:" >&2
      echo "$found" >&2
      failed=1
    fi
    if found="$(nm -u "$binary" 2>/dev/null | grep -E \
      '_(OBJC_CLASS_\$_(NSURLSession|NSMutableURLRequest|NSURLRequest|NSURLConnection|WKWebView|NSTask|NSAppleScript)|nw_[a-z_]+|CFSocket|CFHTTP|CFStreamCreatePairWithSocket|CFReadStreamCreateForHTTP|socket$|connect$|getaddrinfo$|curl_)|URLSession|URLRequest|4DataV10contentsOf')"; then
      echo "$binary uses network calls:" >&2
      echo "$found" >&2
      failed=1
    fi
  done < <(find "$app" -type f)
  # Read it all first: with pipefail, "grep -q" leaving early would look like "not found".
  rights="$(codesign -d --entitlements - --xml "$app" 2>/dev/null || true)"
  if grep -q 'com.apple.security.network' <<< "$rights"; then
    echo "$app may use the network, by its entitlements. Nothing needs that yet." >&2
    failed=1
  fi
  if ! grep -q 'com.apple.security.app-sandbox' <<< "$rights"; then
    echo "$app is not sandboxed." >&2
    failed=1
  fi
fi

[ $failed = 0 ] && echo "No network code outside Sources/Egress."
exit $failed
