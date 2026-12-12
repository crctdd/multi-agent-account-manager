use super::{AppHandle, Arc, Manager, SessionManager};
use std::ffi::{c_char, CStr, CString};
use std::sync::OnceLock;
use serde_json::{json, Value};
use tauri::Listener;

static APP: OnceLock<AppHandle> = OnceLock::new();

extern "C" {
  fn ensemble_connect(send: extern "C" fn(i64, *const c_char));
  fn ensemble_receive(id: i64, json: *const c_char);
}

fn send(id: i64, json: &str) {
  if let Ok(s) = CString::new(json) {
    // The Swift entry point copies UTF-8 before returning.
    unsafe { ensemble_receive(id, s.as_ptr()) }
  }
}

pub fn connect(app: &AppHandle) {
  if APP.set(app.clone()).is_err() { return; }
  for (id, event) in [
    (0, "manager-state-changed"), (-1, "notification-open-target"),
    (-2, "ai-reply-notify"), (-3, "desktop-control-progress")
  ] {
    app.listen(event, move |evt| send(id, evt.payload()));
  }
  unsafe { ensemble_connect(request) }
}

extern "C" fn request(id: i64, input: *const c_char) {
  if input.is_null() { return; }
  let bytes = unsafe { CStr::from_ptr(input) }.to_bytes().to_owned();
  tauri::async_runtime::spawn(async move {
    let result = match serde_json::from_slice::<(String, Value)>(&bytes) {
      Ok((name, args)) => dispatch(APP.get().unwrap().clone(), &name, args).await,
      Err(err) => Err(err.to_string()),
    };
    let response = match result {
      Ok(value) => json!({"result":value}),
      Err(err) => json!({"error":err}),
    };
    send(id, &response.to_string());
  });
}

fn manager_view(app: &AppHandle) -> Result<tauri::Webview, String> {
  let window = app.get_webview_window("manager").ok_or("应用尚未就绪")?;
  Ok(window.as_ref().clone())
}

fn argument<T: serde::de::DeserializeOwned>(args: &Value, key: &str) -> Result<T, String> {
  serde_json::from_value(args[key].clone()).map_err(|_| format!("参数有误：{key}"))
}

include!(concat!(env!("OUT_DIR"), "/ensemble_commands.rs"));
