// Maprisma Playground's gamepad in the KDE system tray (a StatusNotifierItem with a dbusmenu).
// A click opens Maprisma Playground, or, when it is shown, hides it while work runs and closes it
// otherwise (`maprisma-playground --toggle`); the menu opens it on a tab. Its title starts with
// "Maprisma", so the Maprisma Icons panel widget shows it among the others.
mod model;
use maprisma_kit_tray::{Event, Look, MenuItem};
use model::Action;
use std::{path::PathBuf, time::Duration};

const TITLE: &str = "Maprisma Playground";
const ICON: &str = "io.github.ubruckhaus.CosmicMaprismaPlayground-symbolic";
const BUS_NAME: &str = "io.github.ubruckhaus.CosmicMaprismaPlayground.Tray";
/// The gamepad in the theme accent while work runs (data/icons/…-active-symbolic.svg).
const ICON_ACTIVE: &str = "io.github.ubruckhaus.CosmicMaprismaPlayground-active-symbolic";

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

const TOOLTIP: &str = "Try out the AI agents on your computer";

/// The app's menu (with its actions) as the shared tray shows it.
fn menu_of(item: &model::Item) -> MenuItem {
    let entry = if item.separator { MenuItem::separator(item.id) } else { MenuItem::item(item.id, item.label.clone()) };
    entry.children(item.children.iter().map(menu_of).collect())
}

fn look(busy: bool) -> Look {
    Look {
        id: "maprisma-playground".into(),
        title: TITLE.into(),
        icon_name: icon_for(busy).into(),
        attention_icon_name: ICON.into(),
        // The tooltip keeps the plain gamepad.
        tooltip_icon: ICON.into(),
        tooltip_title: TITLE.into(),
        tooltip_body: TOOLTIP.into(),
        menu: menu_of(&model::menu()),
        ..Default::default()
    }
}

/// What a click on the icon or a menu entry does.
fn action_of(event: Event) -> Option<Action> {
    match event {
        Event::Activate { .. } => Some(Action::Toggle),
        Event::SecondaryActivate { .. } => Some(Action::Open(None)),
        Event::Menu(id) => model::menu().activate(id),
        _ => None,
    }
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
    // One tray per session: a second one ends here. Registered now and whenever a watcher
    // (re)appears: Plasma or the shell starting after us, a panel restart.
    let Some((tray, mut events)) = maprisma_kit_tray::start(BUS_NAME, look(false)).await? else {
        return Ok(());
    };
    // The gamepad follows the app's busy marker (checked every second).
    let icon_tray = tray.clone();
    tokio::spawn(async move {
        let marker = busy_marker();
        let mut cache = MarkerCache::default();
        // Work runs in Maprisma Playground (a game, a generation, an agent, a download, the automaton).
        let mut was_busy = false;
        loop {
            let busy = cache.busy(marker.as_deref(), std::path::Path::new("/proc"));
            if busy != was_busy {
                was_busy = busy;
                let _ = icon_tray.update(|l| l.icon_name = icon_for(busy).into()).await;
            }
            tokio::time::sleep(Duration::from_secs(1)).await;
        }
    });
    while let Some(event) = events.recv().await {
        match action_of(event) {
            Some(Action::Quit) => return Ok(()),
            Some(action) => execute(action),
            None => {}
        }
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
    #[test]
    fn the_shared_menu_mirrors_the_apps() {
        let ours = model::menu();
        let shown = menu_of(&ours);
        // The root: id 0, enabled, no label (as the old tray served it).
        assert_eq!((shown.id, shown.enabled, shown.label.as_str()), (0, true, ""));
        assert_eq!(shown.children.len(), ours.children.len());
        for (a, b) in shown.children.iter().zip(&ours.children) {
            assert_eq!((a.id, a.label.as_str(), a.enabled), (b.id, b.label.as_str(), true));
            assert_eq!(a.kind == maprisma_kit_tray::Kind::Separator, b.separator);
        }
        // Clicks map to the same actions as before.
        assert_eq!(action_of(Event::Activate { x: 0, y: 0 }), Some(Action::Toggle));
        assert_eq!(action_of(Event::SecondaryActivate { x: 0, y: 0 }), Some(Action::Open(None)));
        assert_eq!(action_of(Event::Menu(1)), Some(Action::Open(None)));
        assert_eq!(action_of(Event::Menu(12)), Some(Action::Open(Some("automaton"))));
        assert_eq!(action_of(Event::Menu(4)), Some(Action::Quit));
        assert_eq!(action_of(Event::Menu(99)), None);
        assert_eq!(action_of(Event::Scroll { delta: 1, orientation: "vertical".into() }), None);
    }
    #[test]
    fn the_look_starts_idle() {
        let l = look(false);
        assert_eq!((l.id.as_str(), l.title.as_str(), l.icon_name.as_str()), ("maprisma-playground", TITLE, ICON));
        assert_eq!((l.attention_icon_name.as_str(), l.tooltip_icon.as_str()), (ICON, ICON));
        assert_eq!((l.tooltip_title.as_str(), l.tooltip_body.as_str()), (TITLE, TOOLTIP));
        assert_eq!(l.status, maprisma_kit_tray::Status::Active);
        // Busy: only the icon turns green, the tooltip keeps the plain gamepad.
        let busy = look(true);
        assert_eq!((busy.icon_name.as_str(), busy.tooltip_icon.as_str()), (ICON_ACTIVE, ICON));
    }
}
