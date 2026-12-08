// Maprisma Playground's gamepad in the KDE system tray (a StatusNotifierItem with a dbusmenu).
// A click opens Maprisma Playground, or, when it is shown, hides it while work runs and closes it
// otherwise (`maprisma-playground --toggle`); the menu opens it on a tab. Its title starts with
// "Maprisma", so the Maprisma Icons panel widget shows it among the others.
mod model;
mod watcher;
use model::Action;
use std::{collections::HashMap, path::PathBuf, sync::Arc, time::Duration};
use tokio::sync::{Mutex, mpsc};
use zbus::{
    object_server::SignalEmitter,
    zvariant::{OwnedObjectPath, OwnedValue, Value as Variant},
};

const TITLE: &str = "Maprisma Playground";
const ICON: &str = "io.github.ubruckhaus.CosmicMaprismaPlayground-symbolic";
const BUS_NAME: &str = "io.github.ubruckhaus.CosmicMaprismaPlayground.Tray";
/// The gamepad in the theme accent while work runs (data/icons/…-active-symbolic.svg).
const ICON_ACTIVE: &str = "io.github.ubruckhaus.CosmicMaprismaPlayground-active-symbolic";
/// Work runs in Maprisma Playground (a game, a generation, an agent, a download, the automaton).
static BUSY: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);

/// The bar's gamepad: green while work runs, the plain symbolic one otherwise.
fn icon_for(busy: bool) -> &'static str {
    if busy { ICON_ACTIVE } else { ICON }
}
/// The app keeps `$XDG_RUNTIME_DIR/maprisma-playground/busy` (its pid) while work runs.
fn busy_marker() -> Option<PathBuf> {
    let dir = std::env::var_os("XDG_RUNTIME_DIR").filter(|d| std::path::Path::new(d).is_absolute())?;
    Some(PathBuf::from(dir).join("maprisma-playground/busy"))
}
/// The marker's text: a small regular file only (never a link or a FIFO), at most 64 bytes.
fn read_marker(path: &std::path::Path) -> Option<String> {
    use std::io::Read;
    use std::os::unix::fs::OpenOptionsExt;
    let file = std::fs::OpenOptions::new()
        .read(true)
        .custom_flags(libc_flags())
        .open(path)
        .ok()?;
    let meta = file.metadata().ok()?;
    if !meta.is_file() || meta.len() > 64 {
        return None;
    }
    let mut text = String::new();
    file.take(64).read_to_string(&mut text).ok()?;
    Some(text)
}
/// O_NOFOLLOW | O_NONBLOCK (Linux values; the tray runs on Linux only).
const fn libc_flags() -> i32 {
    0o400000 | 0o4000
}
/// The marker counts only while the app that wrote it is still alive (a crash leaves it behind).
#[cfg(test)]
fn busy_from(marker: Option<&std::path::Path>, proc: &std::path::Path) -> bool {
    MarkerCache::default().busy(marker, proc)
}
/// The marker's pid, read again only when the marker changed (its time, size or inode); in between
/// a look at the file and at the app's /proc entry is all it takes.
#[derive(Default)]
struct MarkerCache {
    stamp: Option<(std::time::SystemTime, u64, u64)>,
    pid: Option<u32>,
}
impl MarkerCache {
    fn busy(&mut self, marker: Option<&std::path::Path>, proc: &std::path::Path) -> bool {
        let stamp = marker
            .and_then(|m| std::fs::symlink_metadata(m).ok())
            .filter(|m| m.is_file())
            .and_then(|m| Some((m.modified().ok()?, m.len(), std::os::unix::fs::MetadataExt::ino(&m))));
        let (Some(path), Some(stamp)) = (marker, stamp) else {
            *self = Self::default();
            return false;
        };
        if self.stamp != Some(stamp) {
            self.stamp = Some(stamp);
            self.pid = read_marker(path).and_then(|t| t.trim().parse::<u32>().ok());
        }
        self.pid.is_some_and(|pid| proc.join(pid.to_string()).exists())
    }
}

type Props = HashMap<String, OwnedValue>;
type Layout = (i32, Props, Vec<OwnedValue>);
type Pixmaps = Vec<(i32, i32, Vec<u8>)>;
struct State {
    menu: model::Item,
    revision: u32,
}
type Shared = Arc<Mutex<State>>;
#[derive(Clone)]
struct Menu {
    state: Shared,
    tx: mpsc::UnboundedSender<Action>,
}
fn owned<T: Into<Variant<'static>>>(value: T) -> OwnedValue {
    OwnedValue::try_from(value.into()).unwrap()
}
fn properties(item: &model::Item, names: &[String]) -> Props {
    let mut props = Props::new();
    props.insert("label".into(), owned(item.label.clone()));
    props.insert("enabled".into(), owned(true));
    props.insert("visible".into(), owned(true));
    if !item.children.is_empty() {
        props.insert("children-display".into(), owned("submenu"));
    }
    if item.separator {
        props.insert("type".into(), owned("separator"));
    }
    if !names.is_empty() {
        props.retain(|key, _| names.contains(key));
    }
    props
}
fn layout(item: &model::Item, depth: i32, names: &[String]) -> Layout {
    (
        item.id,
        properties(item, names),
        if depth == 0 {
            vec![]
        } else {
            item.children
                .iter()
                .map(|c| {
                    OwnedValue::try_from(Variant::new(layout(
                        c,
                        if depth < 0 { -1 } else { depth - 1 },
                        names,
                    )))
                    .unwrap()
                })
                .collect()
        },
    )
}
impl Menu {
    async fn dispatch(&self, id: i32, event: &str) -> bool {
        let s = self.state.lock().await;
        let menu = s.menu.clone();
        let Some(item) = menu.find(id) else {
            return false;
        };
        if event == "clicked" {
            if let Some(action) = menu.activate(item.id) {
                let _ = self.tx.send(action);
            }
        }
        true
    }
}
#[zbus::interface(name = "com.canonical.dbusmenu")]
impl Menu {
    #[zbus(property)]
    fn version(&self) -> u32 {
        3
    }
    #[zbus(property)]
    fn text_direction(&self) -> &str {
        "ltr"
    }
    #[zbus(property)]
    fn status(&self) -> &str {
        "normal"
    }
    #[zbus(property)]
    fn icon_theme_path(&self) -> Vec<String> {
        vec![]
    }
    async fn get_layout(
        &self,
        parent_id: i32,
        recursion_depth: i32,
        property_names: Vec<String>,
    ) -> zbus::fdo::Result<(u32, Layout)> {
        let s = self.state.lock().await;
        let menu = s.menu.clone();
        let item = menu
            .find(parent_id)
            .ok_or_else(|| zbus::fdo::Error::InvalidArgs("Unknown menu ID".into()))?;
        Ok((s.revision, layout(item, recursion_depth, &property_names)))
    }
    async fn get_group_properties(
        &self,
        ids: Vec<i32>,
        property_names: Vec<String>,
    ) -> Vec<(i32, Props)> {
        let s = self.state.lock().await;
        let menu = s.menu.clone();
        ids.iter()
            .filter_map(|id| {
                menu.find(*id)
                    .map(|i| (*id, properties(i, &property_names)))
            })
            .collect()
    }
    async fn get_property(&self, id: i32, name: String) -> zbus::fdo::Result<OwnedValue> {
        let s = self.state.lock().await;
        let menu = s.menu.clone();
        menu.find(id)
            .and_then(|i| properties(i, &[]).remove(&name))
            .ok_or_else(|| zbus::fdo::Error::InvalidArgs("Unknown menu property".into()))
    }
    async fn event(&self, id: i32, event_id: String, _data: OwnedValue, _timestamp: u32) {
        self.dispatch(id, &event_id).await;
    }
    async fn event_group(&self, events: Vec<(i32, String, OwnedValue, u32)>) -> Vec<i32> {
        let mut errors = vec![];
        for (id, event, _, _) in events {
            if !self.dispatch(id, &event).await {
                errors.push(id);
            }
        }
        errors
    }
    async fn about_to_show(&self, _id: i32) -> bool {
        false
    }
    async fn about_to_show_group(&self, ids: Vec<i32>) -> (Vec<i32>, Vec<i32>) {
        let s = self.state.lock().await;
        let menu = s.menu.clone();
        (
            vec![],
            ids.into_iter()
                .filter(|id| menu.find(*id).is_none())
                .collect(),
        )
    }
    #[zbus(signal)]
    async fn layout_updated(
        emitter: &SignalEmitter<'_>,
        revision: u32,
        parent: i32,
    ) -> zbus::Result<()>;
}
struct Tray {
    tx: mpsc::UnboundedSender<Action>,
}
#[zbus::interface(name = "org.kde.StatusNotifierItem")]
impl Tray {
    #[zbus(property)]
    fn category(&self) -> &str {
        "ApplicationStatus"
    }
    #[zbus(property)]
    fn id(&self) -> &str {
        "maprisma-playground"
    }
    #[zbus(property)]
    fn title(&self) -> &str {
        TITLE
    }
    #[zbus(property)]
    fn status(&self) -> &str {
        "Active"
    }
    #[zbus(property)]
    fn window_id(&self) -> u32 {
        0
    }
    #[zbus(property)]
    fn icon_name(&self) -> &str {
        icon_for(BUSY.load(std::sync::atomic::Ordering::Relaxed))
    }
    #[zbus(property)]
    fn icon_pixmap(&self) -> Pixmaps {
        vec![]
    }
    #[zbus(property)]
    fn overlay_icon_name(&self) -> &str {
        ""
    }
    #[zbus(property)]
    fn overlay_icon_pixmap(&self) -> Pixmaps {
        vec![]
    }
    #[zbus(property)]
    fn attention_icon_name(&self) -> &str {
        ICON
    }
    #[zbus(property)]
    fn attention_icon_pixmap(&self) -> Pixmaps {
        vec![]
    }
    #[zbus(property)]
    fn attention_movie_name(&self) -> &str {
        ""
    }
    #[zbus(property)]
    fn tool_tip(&self) -> (String, Pixmaps, String, String) {
        (ICON.into(), vec![], TITLE.into(), "Try out the AI agents on your computer".into())
    }
    #[zbus(property)]
    fn item_is_menu(&self) -> bool {
        false
    }
    #[zbus(property)]
    fn menu(&self) -> OwnedObjectPath {
        OwnedObjectPath::try_from("/MenuBar").unwrap()
    }
    fn activate(&self, _x: i32, _y: i32) {
        let _ = self.tx.send(Action::Toggle);
    }
    fn secondary_activate(&self, _x: i32, _y: i32) {
        let _ = self.tx.send(Action::Open(None));
    }
    fn context_menu(&self, _x: i32, _y: i32) {} // The host displays the exported Menu.
    fn scroll(&self, _delta: i32, _orientation: String) {}
    #[zbus(signal)]
    async fn new_status(emitter: &SignalEmitter<'_>, status: &str) -> zbus::Result<()>;
    #[zbus(signal)]
    async fn new_tool_tip(emitter: &SignalEmitter<'_>) -> zbus::Result<()>;
    #[zbus(signal)]
    async fn new_icon(emitter: &SignalEmitter<'_>) -> zbus::Result<()>;
}
/// MAPRISMA_PLAYGROUND, the app next to this tray (the installed bundle's bin/), the link in
/// ~/.local/bin, or one on PATH.
fn playground_bin() -> PathBuf {
    if let Some(path) = std::env::var_os("MAPRISMA_PLAYGROUND") {
        return PathBuf::from(path);
    }
    if let Some(bundle) = std::env::current_exe().ok().and_then(|e| e.parent()?.parent().map(|p| p.to_path_buf())) {
        let app = bundle.join("maprisma-playground");
        if app.is_file() {
            return app;
        }
    }
    let local = PathBuf::from(std::env::var_os("HOME").unwrap_or_default()).join(".local/bin/maprisma-playground");
    if local.exists() { local } else { PathBuf::from("maprisma-playground") }
}

fn execute(action: Action) {
    let args: Vec<&str> = match action {
        Action::Toggle => vec!["--toggle"],
        Action::Open(None) => vec![],
        Action::Open(Some(tab)) => vec!["--test", tab],
        Action::Quit => return,
    };
    if let Ok(mut child) = tokio::process::Command::new(playground_bin())
        .args(args)
        .stdin(std::process::Stdio::null())
        .stdout(std::process::Stdio::null())
        .stderr(std::process::Stdio::null())
        .spawn()
    {
        // A second start hands its words to the running app and ends at once; reap it.
        tokio::spawn(async move {
            let _ = child.wait().await;
        });
    }
}

#[tokio::main(flavor = "current_thread")]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let state = Arc::new(Mutex::new(State { menu: model::menu(), revision: 1 }));
    let (tx, mut rx) = mpsc::unbounded_channel();
    let connection = zbus::connection::Builder::session()?
        .serve_at("/StatusNotifierItem", Tray { tx: tx.clone() })?
        .serve_at("/MenuBar", Menu { state: state.clone(), tx })?
        .build()
        .await?;
    // One tray per session: a second one ends here (zbus would otherwise
    // queue the name request and keep running).
    if connection
        .request_name_with_flags(BUS_NAME, zbus::fdo::RequestNameFlags::DoNotQueue.into())
        .await
        .is_err()
    {
        return Ok(());
    }
    // Registered now and whenever a watcher (re)appears: Plasma or the shell starting after us,
    // a panel restart.
    tokio::spawn(watcher::keep_registered(connection.clone(), BUS_NAME.into()));
    // The gamepad follows the app's busy marker (checked every second).
    let icon_connection = connection.clone();
    tokio::spawn(async move {
        let marker = busy_marker();
        let mut cache = MarkerCache::default();
        loop {
            let busy = cache.busy(marker.as_deref(), std::path::Path::new("/proc"));
            if BUSY.swap(busy, std::sync::atomic::Ordering::Relaxed) != busy
                && let Ok(emitter) = SignalEmitter::new(&icon_connection, "/StatusNotifierItem")
            {
                let _ = Tray::new_icon(&emitter).await;
            }
            tokio::time::sleep(Duration::from_secs(1)).await;
        }
    });
    while let Some(action) = rx.recv().await {
        if action == Action::Quit {
            return Ok(());
        }
        execute(action);
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn gamepad_follows_the_busy_marker() {
        assert_eq!(icon_for(true), ICON_ACTIVE);
        assert_eq!(icon_for(false), ICON);
        let dir = std::env::temp_dir().join(format!("playground-tray-test-{}", std::process::id()));
        let proc = dir.join("proc");
        std::fs::create_dir_all(proc.join("4242")).unwrap();
        let marker = dir.join("busy");
        assert!(!busy_from(None, &proc));
        assert!(!busy_from(Some(&marker), &proc), "no marker: idle");
        std::fs::write(&marker, "4242\n").unwrap();
        assert!(busy_from(Some(&marker), &proc), "marker of a live app: busy");
        std::fs::write(&marker, "4343").unwrap();
        assert!(!busy_from(Some(&marker), &proc), "marker of a dead app: idle");
        std::fs::write(&marker, "junk").unwrap();
        assert!(!busy_from(Some(&marker), &proc));
        std::fs::write(&marker, format!("4242{}", " ".repeat(80))).unwrap();
        assert!(!busy_from(Some(&marker), &proc), "oversized marker: idle");
        let link = dir.join("link");
        std::fs::write(&marker, "4242\n").unwrap();
        std::os::unix::fs::symlink(&marker, &link).unwrap();
        assert!(!busy_from(Some(&link), &proc), "a link is not read");
        let mut cache = MarkerCache::default();
        std::fs::write(&marker, "4242\n").unwrap();
        assert!(cache.busy(Some(&marker), &proc), "cached: busy");
        std::fs::remove_dir(proc.join("4242")).unwrap();
        assert!(!cache.busy(Some(&marker), &proc), "same marker, app gone: idle");
        std::fs::create_dir_all(proc.join("4343")).unwrap();
        std::fs::write(&marker, "4343\n").unwrap();
        assert!(cache.busy(Some(&marker), &proc), "a rewritten marker is read again");
        std::fs::remove_file(&marker).unwrap();
        assert!(!cache.busy(Some(&marker), &proc), "marker gone: idle");
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
