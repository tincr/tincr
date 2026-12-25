//! Several daemons in one process, as an app runs them one after the other.

use std::fs;
use std::io::ErrorKind;
use std::net::TcpListener;
use std::os::fd::OwnedFd;
use std::os::unix::net::UnixDatagram;
use std::path::Path;
use std::sync::{Arc, Mutex, mpsc};
use std::time::{Duration, Instant, SystemTime};

use tinc_tools::cmd::{init, invite};
use tinc_tools::names::{Paths, PathsInput};
use tincr_embed::{Daemon, join, set_log};

const TIMEOUT: Duration = Duration::from_secs(20);

fn paths(dir: &Path) -> Paths {
    Paths::for_cli(&PathsInput {
        confbase: Some(dir.to_owned()),
        ..PathsInput::default()
    })
}

/// The app's end and tincd's.
fn tunnel() -> (UnixDatagram, OwnedFd) {
    let (ours, theirs) = UnixDatagram::pair().unwrap();
    ours.set_read_timeout(Some(Duration::from_millis(200)))
        .unwrap();
    (ours, theirs.into())
}

fn append(path: &Path, text: &str) {
    let old = fs::read_to_string(path).unwrap_or_default();
    fs::write(path, old + text).unwrap();
}

fn packet(from: u8, to: u8, id: u8) -> Vec<u8> {
    let mut p = vec![0x45, 0, 0, 21, 0, 0, 0, 0, 64, 17, 0, 0];
    p.extend([10, 0, 0, from, 10, 0, 0, to, id]);
    p
}

/// Sends until it arrives: the first packets only ask for a key.
fn assert_delivered(from: &UnixDatagram, to: &UnixDatagram, packet: &[u8]) {
    let deadline = Instant::now() + TIMEOUT;
    let mut buf = [0; 2048];
    while Instant::now() < deadline {
        from.send(packet).unwrap();
        match to.recv(&mut buf) {
            Ok(n) if buf[..n] == *packet => return,
            Ok(_) => {}
            Err(e) => assert_eq!(e.kind(), ErrorKind::WouldBlock, "{e}"),
        }
    }
    panic!("not delivered");
}

/// `HOST[:PORT]/SLUG` for bob. Alice listens on `port`.
fn invite_bob(alice: &Path, port: &str) -> String {
    append(
        &alice.join("hosts/alice"),
        &format!("Address = 127.0.0.1 {port}\n"),
    );
    let invite = invite::invite(&paths(alice), None, "bob", false, &[], SystemTime::now());
    invite.unwrap().url.to_string()
}

fn free_port() -> String {
    let probe = TcpListener::bind("127.0.0.1:0").unwrap();
    probe.local_addr().unwrap().port().to_string()
}

#[test]
fn join_and_run_again_in_one_process() {
    let log = Arc::new(Mutex::new(Vec::new()));
    let lines = Arc::clone(&log);
    set_log(move |line| lines.lock().unwrap().push(line.to_owned()));

    let tmp = tempfile::tempdir().unwrap();
    let (alice_dir, bob_dir) = (tmp.path().join("alice"), tmp.path().join("bob"));
    init::run(&paths(&alice_dir), "alice").unwrap();
    append(&alice_dir.join("hosts/alice"), "Subnet = 10.0.0.1\n");
    let port = free_port();
    let url = invite_bob(&alice_dir, &port);

    assert_eq!(join(&bob_dir, &url).unwrap_err().exit_status(), 2);

    let (alice_tun, fd) = tunnel();
    let options = format!("AddressFamily=ipv4\nPort={port}");
    let alice = Daemon::start(&alice_dir, fd, &options, || {}).unwrap();
    join(&bob_dir, &url).unwrap();
    append(&bob_dir.join("hosts/bob"), "Subnet = 10.0.0.2\n");

    for round in 1..=2 {
        let (bob_tun, fd) = tunnel();
        let (exited, exit) = mpsc::channel();
        let bob = Daemon::start(&bob_dir, fd, "Port=0", move || exited.send(()).unwrap()).unwrap();
        assert_delivered(&bob_tun, &alice_tun, &packet(2, 1, round));
        assert_delivered(&alice_tun, &bob_tun, &packet(1, 2, round));
        let nodes = bob.request("3").unwrap();
        assert_eq!(nodes.last().unwrap(), "18 3", "{nodes:?}");
        assert_eq!(nodes.len(), 3, "{nodes:?}");

        assert!(exit.try_recv().is_err());
        drop(bob);
        exit.try_recv().unwrap();
    }
    drop(alice);

    let log = log.lock().unwrap();
    // The other test may log here, too.
    let starts = |name| {
        let line = format!("tincd starting, name={name}");
        log.iter().filter(|l| l.ends_with(&line)).count()
    };
    assert_eq!((starts("alice"), starts("bob")), (1, 2), "{log:#?}");
}

#[test]
fn errors_end_the_daemon_and_nothing_else() {
    let tmp = tempfile::tempdir().unwrap();
    let dir = tmp.path().join("carol");

    let (_tun, fd) = tunnel();
    let Err(e) = Daemon::start(&dir, fd, "Port=0", || unreachable!()) else {
        panic!("started without a configuration");
    };
    assert!(e.contains("tinc.conf"), "{e}");

    init::run(&paths(&dir), "carol").unwrap();
    let (_tun, fd) = tunnel();
    let (exited, exit) = mpsc::channel();
    let daemon = Daemon::start(&dir, fd, "Port=0", move || exited.send(()).unwrap()).unwrap();
    // tincd hangs up on it, and nobody could stop it any more.
    assert!(daemon.request("bad").is_err());
    exit.recv_timeout(TIMEOUT).unwrap();
    assert!(daemon.request("3").is_err());
}
