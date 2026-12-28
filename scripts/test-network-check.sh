#!/bin/bash
# Checks the checker: every way we know to reach the network has to be found by check-network.sh,
# and ordinary code must not be.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/scripts" "$work/Sources/Somewhere" "$work/Sources/Egress"
cp scripts/check-network.sh "$work/scripts/"
failed=0

try() {  # try <found|clean> <file name> <code>
  rm -f "$work"/Sources/Somewhere/*
  printf '%b\n' "$3" > "$work/Sources/Somewhere/$2"
  result=clean
  "$work/scripts/check-network.sh" > /dev/null 2>&1 || result=found
  if [ "$result" != "$1" ]; then
    echo "expected $1, was $result: $3" >&2
    failed=1
  fi
}

while IFS= read -r code; do [ -z "$code" ] || try found a.swift "$code"; done <<'CODE'
let task = URLSession.shared.dataTask(with: url)
import Network
import class Network.NWConnection
import  CFNetwork
import Darwin.POSIX.netdb
let data = try Data(contentsOf: url)
let data = try Data.init(contentsOf: url)
let data: Data = try .init(contentsOf: url)
let data = try Data(\n    contentsOf: url)
let data = NSData(contentsOf: url)
let text = try String(contentsOf: url, encoding: .utf8)
let image = NSImage(byReferencing: url)
let image = NSImage(contentsOf: url)
let image = CGImageSourceCreateWithURL(url as CFURL, nil)
let image = CIImage(contentsOf: url)
for try await line in url.lines {}
for try await byte in url.resourceBytes {}
let player = AVPlayer(url: url)
let asset = AVURLAsset(url: url)
let stream = InputStream(url: url)
Stream.getStreamsToHost(withName: host, port: 80, inputStream: &i, outputStream: &o)
let service = NetService(domain: "", type: "", name: "")
let session = MCSession(peer: peer)
let store = NSUbiquitousKeyValueStore.default
let database = CKContainer.default()
let tool = Process()
posix_spawn(&pid, "/usr/bin/curl", nil, nil, arguments, nil)
let script = NSAppleScript(source: text)
let fd = socket (AF_INET, SOCK_STREAM, 0)
let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
sendto(fd, bytes, count, 0, address, length)
let type = NSClassFromString(name)
let handle = dlopen("libcurl.dylib", RTLD_NOW)
NSWorkspace.shared.open(url)
struct Page: View { var body: some View { AsyncImage(url: url) } }
let web = WKWebView()
let document = try XMLDocument(contentsOf: url)
let elsewhere = "https://example.com/model"
let similar = "https://huggingface.co.example.com/model"
let plain = "http://huggingface.co/tencent/file"
let cloud = "https://api.anthropic.com/v1/messages"
let console = "https://platform.claude.com/keys"
let gateway = CloudGateway()
Link("New Issue on GitHub", destination: page)
Link(tr("New Issue on GitHub"), destination: page)
CODE
try found a.cc 'int fd = socket(AF_INET, SOCK_STREAM, 0);'
try found a.hpp '#include <sys/socket.h>'
try found a.m 'NSURLSession *session = NSURLSession.sharedSession;'

while IFS= read -r code; do [ -z "$code" ] || try clean a.swift "$code"; done <<'CODE'
let items = lines.map(\\.text)
connections.append(1)
NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration)
let source = CGImageSourceCreateWithData(data, nil)
let process = ProcessInfo.processInfo
let model = "https://huggingface.co/tencent/file"
let data = "https://raw.githubusercontent.com/tesseract-ocr/file"
func websiteName() -> String { "socket" }
CODE

[ $failed = 0 ] && echo "The network check finds what it should."
exit $failed
