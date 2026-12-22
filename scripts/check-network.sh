#!/bin/bash
# Fails when network code exists outside Sources/Egress.
#
#   scripts/check-network.sh                      checks the source
#   scripts/check-network.sh dist/Overgloss.app   also checks the built app (macOS)
set -euo pipefail
cd "$(dirname "$0")/.."
failed=0

names='URLSession|URLRequest|URLProtocol|NSURLConnection|NWConnection|NWListener|NWBrowser|NWEndpoint|NetworkConnection'
names+='|NetworkListener|WKWebView|WebView|WebPage|AsyncImage|CFNetwork|CFSocket|CFStream|CFHTTP|CFReadStream|CFWriteStream'
names+='|SCNetwork|getaddrinfo|nw_[a-z_]+|\bsocket\(|\bconnect\(|NSURLDownload|dlopen|dlsym'
names+='|(Data|String|NSData|NSImage|NSString|Dictionary|Array|XMLParser|Bundle)\(contentsOf(URL|:)|import (Network|WebKit|CFNetwork)\b'
if found="$(grep -rnE "$names" Sources --include='*.swift' --include='*.m' --include='*.mm' --include='*.c' \
  --include='*.cpp' --include='*.h' | grep -v '^Sources/Egress/')"; then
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
      '_(OBJC_CLASS_\$_(NSURLSession|NSMutableURLRequest|NSURLRequest|NSURLConnection|WKWebView)|nw_[a-z_]+|CFSocket|CFHTTP|CFStreamCreatePairWithSocket|CFReadStreamCreateForHTTP|socket$|connect$|getaddrinfo$|curl_)|URLSession|URLRequest')"; then
      echo "$binary uses network calls:" >&2
      echo "$found" >&2
      failed=1
    fi
  done < <(find "$app" -type f)
  if codesign -d --entitlements - --xml "$app" 2>/dev/null | grep -q 'com.apple.security.network'; then
    echo "$app may use the network, by its entitlements. Nothing needs that yet." >&2
    failed=1
  fi
  if ! codesign -d --entitlements - --xml "$app" 2>/dev/null | grep -q 'com.apple.security.app-sandbox'; then
    echo "$app is not sandboxed." >&2
    failed=1
  fi
fi

[ $failed = 0 ] && echo "No network code outside Sources/Egress."
exit $failed
