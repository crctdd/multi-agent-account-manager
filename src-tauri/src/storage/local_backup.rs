use super::{detect_conflicts, migrate_from_value, now_ms, AccountsStoreFile, LoadedAccountsStore, STORE_VERSION};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::collections::HashMap;
use std::fs;
use std::io::{ErrorKind, Write};
use std::os::unix::fs::OpenOptionsExt;
use std::path::{Path, PathBuf};
use std::sync::{LazyLock, Mutex};
use uuid::Uuid;

const QUICK: &str = "quick.backup";
const LOCKED: &str = "配置已保护，请先恢复配置";
const CHANGED: &str = "配置文件已更改，请重新打开应用";
const INVALID: &str = "备份损坏或版本不兼容";
const NORMAL: &str = "normal";
const DAMAGED: &str = "damaged";

// All writes, including automatic sync, must match the file actually loaded.
#[derive(Default)]
struct Baseline {
    digest: Option<String>,
    protected: bool,
    unreadable: bool,
    prepared: bool,
}
static STORES: LazyLock<Mutex<HashMap<PathBuf, Baseline>>> = LazyLock::new(|| Mutex::new(HashMap::new()));

#[derive(Clone, Default, Serialize, Deserialize)]
pub struct Preferences {
    pub palette: String,
    pub appearance: String,
    pub language: String,
}

#[derive(Serialize, Deserialize)]
struct Quick {
    saved_at: u64,
    preferences: Preferences,
    store: AccountsStoreFile,
}

fn hash(bytes: &[u8]) -> String {
    format!("{:x}", Sha256::digest(bytes))
}

fn dir(path: &Path) -> PathBuf {
    path.with_file_name("LocalBackups")
}

fn setup(path: &Path) -> Result<(), String> {
    let folder = dir(path);
    fs::create_dir_all(&folder).map_err(|_| "无法创建本机备份目录")?;
    #[cfg(target_os = "ios")]
    {
        extern "C" { fn ensemble_prepare_archive(path: *const std::ffi::c_char) -> bool; }
        let name = std::ffi::CString::new(folder.as_os_str().as_encoded_bytes()).map_err(|_| "备份路径无效")?;
        if !unsafe { ensemble_prepare_archive(name.as_ptr()) } {
            return Err("无法保护本机备份目录".into());
        }
    }
    Ok(())
}

fn atomic(path: &Path, bytes: &[u8]) -> Result<(), String> {
    let tmp = path.with_file_name(format!(".ensemble-{}.tmp", Uuid::new_v4()));
    let mut file = fs::OpenOptions::new().create_new(true).write(true).mode(0o600)
        .open(&tmp).map_err(|_| "无法创建临时配置文件")?;
    let result = file.write_all(bytes).and_then(|_| file.sync_all()).and_then(|_| fs::rename(&tmp, path));
    if result.is_err() { let _ = fs::remove_file(&tmp); }
    result.map_err(|_| "保存失败，请检查可用空间".into())
}

fn files(path: &Path, kind: &str) -> Result<Vec<(u64, String, PathBuf)>, String> {
    let mut list = Vec::new();
    for entry in fs::read_dir(dir(path)).map_err(|_| "无法读取本机备份目录")? {
        let entry = entry.map_err(|_| "无法读取备份")?;
        let name = entry.file_name();
        let Some(stem) = name.to_str().and_then(|s| s.strip_suffix(".json")) else { continue };
        let Some((seq, sha)) = stem.strip_prefix(kind).and_then(|s|s.strip_prefix('-')).and_then(|s|s.split_once('-')) else {continue};
        if let Ok(n) = seq.parse::<u64>() {
            if sha.len()==64 && sha.bytes().all(|b| b.is_ascii_hexdigit()) {
                list.push((n,sha.to_owned(),entry.path()));
            }
        }
    }
    list.sort_unstable_by(|a,b| b.0.cmp(&a.0));
    Ok(list)
}

fn archive(path: &Path, kind: &str, bytes: &[u8], sha: &str) -> Result<(), String> {
    let list = files(path, kind)?;
    let limit = if kind == NORMAL { 3 } else { 2 };
    let duplicate = list.first().is_some_and(|(_, digest, file)| {
        digest == sha && fs::read(file).is_ok_and(|old| old == bytes)
    });
    if !duplicate {
        let seq = now_ms().max(list.first().map_or(1, |f| f.0.saturating_add(1)));
        let target = dir(path).join(format!("{kind}-{seq}-{sha}.json"));
        atomic(&target,bytes)?;
    }
    let keep = if duplicate {limit} else {limit-1};
    for (_,_,file) in list.into_iter().skip(keep) {
        fs::remove_file(file).map_err(|_| "无法整理本机备份")?;
    }
    Ok(())
}

fn decode(bytes: &[u8]) -> Result<(AccountsStoreFile,bool),String> {
    let root: Value = serde_json::from_slice(bytes).map_err(|_| INVALID)?;
    let count = root.get("accounts").and_then(Value::as_array).ok_or(INVALID)?.len();
    if root.get("version").is_some_and(|v| v.as_u64().is_none_or(|n| n>STORE_VERSION as u64)) {
        return Err(INVALID.into());
    }
    if root.get("settings").is_some_and(|s| !s.is_object()) { return Err(INVALID.into()); }
    if root.get("version").and_then(Value::as_u64)==Some(STORE_VERSION as u64)
        && root.get("pendingCleanup").is_some() {
        // Canonical files must also pass strict decoding before a tolerant migration.
        serde_json::from_slice::<AccountsStoreFile>(bytes).map_err(|_|INVALID)?;
    }
    let (store,migrated) = migrate_from_value(root)?;
    if store.accounts.len()!=count { return Err(INVALID.into()); }
    Ok((store,migrated))
}

fn latest(path: &Path) -> Option<AccountsStoreFile> {
    files(path,NORMAL).ok()?.into_iter().find_map(|(_,sha,file)| {
        let bytes=fs::read(file).ok()?;
        if hash(&bytes)!=sha {return None}
        let (store,_) = decode(&bytes).ok()?;
        detect_conflicts(&store.accounts).is_empty().then_some(store)
    })
}

fn disk(path: &Path) -> Result<Option<Vec<u8>>,String> {
    match fs::read(path) {
        Ok(bytes) => Ok(Some(bytes)),
        Err(e) if e.kind()==ErrorKind::NotFound => Ok(None),
        Err(_) => Err("无法读取配置，请解锁设备后重新打开应用".into()),
    }
}

fn verify(path:&Path, state:&Baseline) -> Result<Option<Vec<u8>>,String> {
    if state.unreadable {return Err("无法读取原配置，请重新打开应用".into())}
    let current=disk(path)?;
    if current.as_deref().map(hash)!=state.digest { return Err(CHANGED.into()); }
    Ok(current)
}

pub fn protected(path: &Path) -> bool {
    STORES.lock().map_or(true,|m|m.get(path).is_none_or(|s|s.protected))
}

pub fn load_or_migrate_store(path: &Path) -> LoadedAccountsStore {
    let mut map = STORES.lock().unwrap_or_else(|e|e.into_inner());
    let state = map.entry(path.to_owned()).or_default();
    *state = Baseline {protected:true, unreadable:true, ..Default::default()};
    let fallback = |msg:&str| LoadedAccountsStore {
        store:AccountsStoreFile::default(), conflicts:vec![], startup_notice:Some(msg.into())
    };
    let prepared = setup(path);
    state.prepared = prepared.is_ok();
    for folder in [dir(path),path.parent().unwrap().to_owned()] {
        if let Ok(entries)=fs::read_dir(folder) {
            for entry in entries.flatten() {
                let name=entry.file_name();
                let file=name.to_string_lossy();
                let id = file.strip_prefix(".ensemble-").and_then(|s|s.strip_suffix(".tmp"))
                    .or_else(||file.strip_prefix(".accounts.json.tmp."));
                if id.is_some_and(|s|Uuid::parse_str(s).is_ok()) {
                    let _=fs::remove_file(entry.path());
                }
            }
        }
    }
    let current=match disk(path) { Ok(raw)=>raw, Err(e)=>return fallback(&e) };
    state.unreadable=false;
    let Some(raw)=current else {
        if let Err(err) = prepared {
            state.unreadable = true;
            return fallback(&err);
        }
        if ![NORMAL,DAMAGED].iter().all(|kind| files(path,kind).is_ok_and(|l|l.is_empty()))
            || dir(path).join(QUICK).try_exists().unwrap_or(true) {
            return fallback("未找到原配置");
        }
        state.protected=false;
        return LoadedAccountsStore {store:Default::default(),conflicts:vec![],startup_notice:None}
    };
    let digest=hash(&raw);
    state.digest=Some(digest.clone());
    let Ok((mut store,migrated))=decode(&raw) else {
        if let Err(err)=prepared.and_then(|_|archive(path,DAMAGED,&raw,&digest)){return fallback(&err)}
        return fallback("配置文件损坏，已保留原文件");
    };
    let conflicts=detect_conflicts(&store.accounts);
    state.protected=false;
    let notice=if !conflicts.is_empty() {
        store.last_committed = None;
        Some("检测到账号 UUID 归属冲突，请先处理".to_string())
    } else if let Err(err)=prepared.and_then(|_|archive(path,NORMAL,&raw,&digest)) {
        Some(err)
    } else if migrated {
        write(path,&store,state,false).err()
    } else {None};
    LoadedAccountsStore {store,conflicts,startup_notice:notice}
}

fn write(path:&Path,store:&AccountsStoreFile,state:&mut Baseline,restoring:bool)->Result<(),String>{
    if state.protected && !restoring {return Err(LOCKED.into())}
    let current=verify(path,state)?;
    if !state.prepared || !dir(path).is_dir() {
        setup(path)?;
        state.prepared = true;
    }
    let raw=serde_json::to_vec_pretty(store).map_err(|_|"无法保存配置")?;
    if let Some(old)=current {
        let previous = state.digest.as_deref().ok_or(CHANGED)?;
        if state.protected {
            archive(path,DAMAGED,&old,previous)?;
        } else {
            if raw==old {return Ok(())}
            archive(path,NORMAL,&old,previous)?;
        }
    }
    atomic(path,&raw)?;
    let digest=hash(&raw);
    state.digest=Some(digest.clone());
    state.protected=false;
    // The commit already succeeded. Retry a failed snapshot before the next change.
    if let Err(err)=archive(path,NORMAL,&raw,&digest) {eprintln!("自动存档失败: {err}");}
    Ok(())
}

pub fn save_store_atomic(path:&Path,store:&AccountsStoreFile)->Result<(),String>{
    let mut map=STORES.lock().map_err(|_|LOCKED)?;
    write(path,store,map.get_mut(path).ok_or(LOCKED)?,false)
}

fn read_quick(path:&Path)->Result<Quick,String>{
    let raw=fs::read(dir(path).join(QUICK)).map_err(|_|"无法读取快速备份")?;
    let (checksum,body)=raw.split_at_checked(32).ok_or(INVALID)?;
    if Sha256::digest(body).as_slice()!=checksum {return Err(INVALID.into())}
    let data:Quick=serde_json::from_slice(body).map_err(|_|INVALID)?;
    if data.store.version!=STORE_VERSION || !detect_conflicts(&data.store.accounts).is_empty(){
        return Err(INVALID.into())
    }
    Ok(data)
}

pub fn status(path:&Path) -> Value {
    let locked=STORES.lock().unwrap_or_else(|e|e.into_inner());
    let state=locked.get(path);
    let protected=state.is_none_or(|s|s.protected);
    let available=state.is_some_and(|s|!s.unreadable);
    let quick=read_quick(path).ok();
    json!({"savedAt":quick.map(|q|q.saved_at),"exists":dir(path).join(QUICK).exists(),
      "protected":protected,"available":available,
      "automatic": protected && available && latest(path).is_some()})
}

pub fn quick_save(path:&Path, prefs:Preferences) -> Result<(),String> {
    let map=STORES.lock().map_err(|_|LOCKED)?;
    let state=map.get(path).ok_or(LOCKED)?;
    if state.protected {return Err(LOCKED.into())}
    let raw=verify(path,state)?.ok_or("尚无可备份的配置")?;
    setup(path)?;
    // Preserve all committed values, including proxy settings and archived topics.
    let store: AccountsStoreFile = serde_json::from_slice(&raw).map_err(|_|INVALID)?;
    if store.version != STORE_VERSION { return Err(INVALID.into()); }
    if !detect_conflicts(&store.accounts).is_empty() {return Err("请先处理账号冲突".into())}
    let data=Quick{saved_at:now_ms(),preferences:prefs,store};
    let body=serde_json::to_vec(&data).map_err(|_|INVALID)?;
    let mut encoded=Sha256::digest(&body).to_vec();
    encoded.extend_from_slice(&body);
    atomic(&dir(path).join(QUICK),&encoded)
}

pub fn clear(path:&Path) -> Result<(),String> {
    let _guard=STORES.lock().map_err(|_|LOCKED)?;
    fs::remove_file(dir(path).join(QUICK)).map_err(|_|"未能清除快速备份".into())
}

pub fn restore(path:&Path,source:&str) -> Result<(AccountsStoreFile,Option<Preferences>),String> {
    let mut map=STORES.lock().map_err(|_|LOCKED)?;
    let state=map.get_mut(path).ok_or(LOCKED)?;
    let (mut store,prefs)=match source {
        "quick" => { let data=read_quick(path)?; (data.store,Some(data.preferences)) }
        "automatic" if state.protected => (latest(path).ok_or("没有可用的自动存档")?,None),
        "reset" if state.protected && latest(path).is_none() && read_quick(path).is_err() => (AccountsStoreFile::default(),None),
        _ => return Err("恢复方式无效".into()),
    };
    // A historical cleanup queue must never delete a current WebKit profile.
    store.pending_cleanup.clear();
    store.settings.webdav.ensure_device_id();
    write(path,&store,state,true)?;
    Ok((store,prefs))
}

#[cfg(test)]
mod tests {
    use super::*;

    struct Fixture(PathBuf);
    impl Fixture {
        fn new() -> Self {
            Self(std::env::temp_dir().join(Uuid::new_v4().to_string()).join("accounts.json"))
        }
    }
    impl Drop for Fixture {
        fn drop(&mut self) {
            fs::remove_dir_all(self.0.parent().unwrap()).unwrap();
        }
    }

    fn change(path: &Path, label: &str) -> AccountsStoreFile {
        let mut data = AccountsStoreFile::default();
        data.settings.webdav.ensure_device_id();
        data.accounts.push(serde_json::from_value(json!({
            "providerId":"cue","uuid":"957acce4-8e76-4178-bda3-ba9e74bff9bf",
            "alias":label,"createdAtMs":100
        })).unwrap());
        save_store_atomic(path, &data).unwrap();
        data
    }

    #[test]
    fn rotate_only_on_change_and_skip_bad_snapshot() {
        let path = &Fixture::new().0;
        assert!(load_or_migrate_store(path).startup_notice.is_none());
        for label in ["one","two","three","four"] {
            change(path,label);
        }
        let list = files(path,NORMAL).unwrap();
        assert_eq!(list.len(),3);
        let data: AccountsStoreFile = serde_json::from_slice(&fs::read(path).unwrap()).unwrap();
        save_store_atomic(path,&data).unwrap();
        assert_eq!(list, files(path,NORMAL).unwrap());
        fs::write(&list[0].2,b"{}").unwrap();
        fs::write(path,b"broken").unwrap();
        load_or_migrate_store(path);
        assert!(protected(path));
        assert_eq!(status(path)["automatic"],true);
        assert!(restore(path,"reset").is_err());
        assert_eq!(restore(path,"automatic").unwrap().0.accounts[0].alias,"three");
        assert!(!protected(path));
        assert_eq!(fs::read(&files(path,DAMAGED).unwrap()[0].2).unwrap(),b"broken");
    }

    #[test]
    fn lock_failed_load_and_keep_two_originals() {
        let path = &Fixture::new().0;
        load_or_migrate_store(path);
        for broken in [b"{".as_slice(),br#"{"accounts":[null]}"#,br#"{"version":99,"accounts":[]}"#] {
            fs::write(path,broken).unwrap();
            let mut loaded = load_or_migrate_store(path);
            assert!(loaded.startup_notice.is_some() && protected(path));
            loaded.store.settings.webdav.ensure_device_id();
            assert!(save_store_atomic(path,&loaded.store).is_err());
            loaded.store.settings.auto_approve = true;
            assert!(save_store_atomic(path,&loaded.store).is_err());
            assert!(quick_save(path,Preferences::default()).is_err());
            assert_eq!(fs::read(path).unwrap(),broken);
            let list = files(path,DAMAGED).unwrap();
            load_or_migrate_store(path);
            assert_eq!(list,files(path,DAMAGED).unwrap());
        }
        assert_eq!(files(path,DAMAGED).unwrap().len(),2);
        restore(path,"reset").unwrap();
        assert!(!protected(path));
    }

    #[test]
    fn quick_replaces_restores_and_clears_independently() {
        let path = &Fixture::new().0;
        load_or_migrate_store(path);
        change(path,"first");
        quick_save(path,Preferences::default()).unwrap();
        let mut second=change(path,"second");
        second.settings.auto_approve=true;
        second.settings.webdav.username="backup-user".into();
        second.pending_cleanup.push(super::super::AccountKey {
            uuid: Uuid::new_v4().to_string(),
            provider_id: crate::providers::ProviderId::cue(),
        });
        save_store_atomic(path,&second).unwrap();
        quick_save(path,Preferences {palette:"iris".into(),appearance:"dark".into(),language:"en".into()}).unwrap();
        let stamp = status(path)["savedAt"].as_u64().unwrap();
        assert!(stamp>0);
        change(path,"third");
        load_or_migrate_store(path);
        assert_eq!(status(path)["savedAt"],stamp);
        let (store,prefs) = restore(path,"quick").unwrap();
        assert_eq!(store.accounts[0].alias,"second");
        assert_eq!(prefs.unwrap().palette,"iris");
        assert!(store.settings.auto_approve && store.pending_cleanup.is_empty());
        assert_eq!(store.settings.webdav.username,"backup-user");
        assert_eq!(status(path)["savedAt"],stamp);
        let original = fs::read(path).unwrap();
        let normal = files(path,NORMAL).unwrap();
        clear(path).unwrap();
        assert_eq!(status(path)["exists"],false);
        assert!(restore(path,"quick").is_err());
        assert_eq!(fs::read(path).unwrap(),original);
        assert_eq!(files(path,NORMAL).unwrap(),normal);
    }

    #[test]
    fn reject_bad_quick_and_external_changes() {
        let path = &Fixture::new().0;
        load_or_migrate_store(path);
        let data = change(path,"safe");
        let raw = fs::read(path).unwrap();
        quick_save(path,Preferences::default()).unwrap();
        let quick = dir(path).join(QUICK);
        let mut broken = fs::read(&quick).unwrap();
        broken[0] ^= 1;
        fs::write(&quick,&broken).unwrap();
        assert!(restore(path,"quick").is_err());
        assert_eq!(status(path)["exists"],true);
        assert!(status(path)["savedAt"].is_null());
        assert_eq!(fs::read(path).unwrap(),raw);
        fs::write(path,b"unexpected").unwrap();
        assert!(save_store_atomic(path,&data).is_err());
        assert!(quick_save(path,Preferences::default()).is_err());
        assert_eq!(fs::read(&quick).unwrap(),broken);
        assert_eq!(fs::read(path).unwrap(),b"unexpected");
        clear(path).unwrap();
    }

    #[test]
    fn clean_only_owned_temps_and_handle_unreadable_or_missing_data() {
        let path = &Fixture::new().0;
        load_or_migrate_store(path);
        change(path,"saved");
        let export = path.with_file_name("export.json");
        let old_temp = path.with_file_name(format!(".accounts.json.tmp.{}",Uuid::new_v4().simple()));
        fs::write(&old_temp,b"partial").unwrap();
        let temp = dir(path).join(format!(".ensemble-{}.tmp",Uuid::new_v4()));
        fs::write(&export,b"export").unwrap();
        fs::write(&temp,b"partial").unwrap();
        fs::remove_file(path).unwrap();
        fs::create_dir(path).unwrap();
        load_or_migrate_store(path);
        assert!(protected(path) && !temp.exists() && !old_temp.exists() && export.exists());
        assert_eq!(status(path)["available"],false);
        fs::remove_dir(path).unwrap();
        assert!(restore(path,"automatic").is_err());
        load_or_migrate_store(path);
        assert!(protected(path));
        assert_eq!(restore(path,"automatic").unwrap().0.accounts[0].alias,"saved");
    }
}
