"""Generate the native dispatch table from the existing Tauri commands (no JS bridge)."""
from pathlib import Path
import re
import sys

src = Path("src/lib.rs").read_text()
excluded = set("""
check_for_updates download_and_install_update get_community_qr window_control
prewarm_account reveal_downloaded_file pick_download_directory pick_local_attachment_files
set_ui_zoom set_desktop_drawer_open set_desktop_left_pane_width
get_browser_bridge_status update_browser_bridge_config open_browser_extension_dir
get_im_channel_statuses save_im_channel delete_im_channel start_wechat_ilink_qr_login poll_wechat_ilink_qr_login
get_local_mcp_status update_local_mcp_server upsert_mcp_server delete_mcp_server test_mcp_server
check_desktop_control_permissions open_desktop_permission_settings
""".split())

def field(name):
    return re.sub(r"_([a-z])", lambda m: m[1].upper(), name)

arms = []
for name, raw in re.findall(r"async fn (\w+)\((.*?)\)\s*-> Result<", src, re.S):
    if name in excluded:
        continue
    args = []
    for pair in raw.replace("State<'_, Arc<SessionManager>>", "SessionState").split(","):
        if not pair.strip():
            continue
        key, typ = map(str.strip, pair.split(":", 1))
        if typ == "AppHandle":
            args.append("app.clone()")
        elif typ == "SessionState":
            args.append("app.state::<Arc<SessionManager>>()")
        elif typ == "tauri::Webview":
            args.append('manager_view(&app)?')
        else:
            args.append(f'argument(&args, "{field(key)}")?')
    call = f'super::{name}({", ".join(args)})'
    arms.append(f'    "{name}" => serde_json::to_value(Box::pin({call}).await?),')
supported = {arm.split('"')[1] for arm in arms} | {"set_avatar"}
swift = "\n".join(p.read_text() for p in Path("plugins/account-session/ios/Sources").glob("Ensemble*.swift"))
used = set(re.findall(r'(?:run|perform)\(\s*"([a-z_0-9]+)"', swift))
if missing := used - supported:
    raise ValueError(f"Unbound Swift commands: {sorted(missing)}")
if supported & excluded or len(arms) < 100:
    raise ValueError("Unexpected command surface")
Path(sys.argv[1]).write_text("""
async fn dispatch(app: AppHandle, name: &str, args: Value) -> Result<Value, String> {
  match name {
""" + "\n".join(arms) + """
    "set_avatar" => return app.state::<Arc<SessionManager>>().set_avatar(
       argument(&args, "key")?, argument(&args, "jpeg")?).await,
    _ => return Err("不支持此操作".into()),
  }.map_err(|err| err.to_string())
}
""")
