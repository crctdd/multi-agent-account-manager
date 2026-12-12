#!/bin/bash
set -euo pipefail
: "${GITHUB_ACTIONS:?Run on a macOS Actions runner}"
work=$(mktemp -d "$RUNNER_TEMP/ensemble-backup.XXXXXX")
mkdir -p "$work/src/storage"
cp src-tauri/src/{providers,storage}.rs "$work/src/"
cp src-tauri/src/storage/local_backup.rs "$work/src/storage/"
cp src-tauri/Cargo.lock "$work/"
cat > "$work/src/lib.rs" <<'RS'
#![allow(dead_code)]
mod providers;
mod storage;
RS
cat > "$work/Cargo.toml" <<'TOML'
[package]
name = "ensemble-backup-tests"
version = "0.1.0"
edition = "2021"
[dependencies]
serde = { version = "1", features = ["derive"] }
serde_json = "1"
url = "2"
uuid = { version = "1", features = ["v4"] }
sha2 = "0.10"
TOML
cargo test --manifest-path "$work/Cargo.toml" --lib storage::local_backup::tests
