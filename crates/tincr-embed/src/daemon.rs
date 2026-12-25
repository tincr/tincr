use std::io::{self, BufRead, BufReader, Write};
use std::net::Shutdown;
use std::os::fd::OwnedFd;
use std::os::unix::net::UnixStream;
use std::path::Path;
use std::sync::{Mutex, PoisonError, mpsc};
use std::thread::{self, JoinHandle};
use std::time::Duration;

use nix::sys::signal::{SigHandler, Signal, signal};
use tinc_conf::{Config, Source, parse_line};
use tincd::{Host, catch_panic};

const ANSWER_TIMEOUT: Duration = Duration::from_secs(5);

/// A tincd on a thread of this process. Dropping it stops tincd.
pub struct Daemon {
    control: Mutex<Control>,
    thread: Option<JoinHandle<()>>,
}

impl Daemon {
    /// Returns once tincd is up. `exited` is called when it has ended,
    /// asked to or not.
    ///
    /// # Errors
    /// Why tincd did not start. `exited` is not called then.
    pub fn start(
        dir: &Path,
        tunnel: OwnedFd,
        options: &str,
        exited: impl FnOnce() + Send + 'static,
    ) -> Result<Self, String> {
        // As in every Rust program, but here `main` is not ours.
        // SAFETY: no handler that could be unsafe.
        #[expect(unsafe_code)]
        unsafe { signal(Signal::SIGPIPE, SigHandler::SigIgn) }.map_err(|e| e.to_string())?;

        let options = parse_options(options)?;
        let dir = dir.to_owned();
        let (ours, theirs) = UnixStream::pair().map_err(|e| e.to_string())?;
        ours.set_read_timeout(Some(ANSWER_TIMEOUT))
            .and_then(|()| theirs.set_nonblocking(true))
            .map_err(|e| e.to_string())?;
        let host = Host::Thread {
            control: theirs,
            tunnel,
        };
        let (started, starting) = mpsc::channel();
        let thread = thread::Builder::new()
            .name("tincd".into())
            .spawn(move || {
                // A daemon stays on the thread it was set up on.
                let daemon = catch_panic(|| {
                    tincd::Daemon::setup(None, &dir, host, &options, None)
                        .map(tincd::Bound::start)
                        .map_err(|e| e.to_string())
                })
                .unwrap_or_else(|| Err("tincd panicked".into()));
                let daemon = match daemon {
                    Ok(daemon) => daemon,
                    Err(e) => {
                        let _ = started.send(Err(e));
                        return;
                    }
                };
                let _ = started.send(Ok(()));
                let _ = catch_panic(|| daemon.run());
                exited();
            })
            .map_err(|e| e.to_string())?;
        starting.recv().map_err(|e| e.to_string())??;
        Ok(Self {
            control: Mutex::new(Control {
                stream: BufReader::new(ours),
                partial: Vec::new(),
                pending: 0,
            }),
            thread: Some(thread),
        })
    }

    /// The lines of the reply to a control request, given without its
    /// leading `18`.
    ///
    /// # Errors
    /// tincd has ended or does not answer.
    pub fn request(&self, request: &str) -> io::Result<Vec<String>> {
        self.control
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .request(request)
    }
}

impl Drop for Daemon {
    fn drop(&mut self) {
        // tincd ends without its control connection. An error means that it
        // has already.
        let control = self.control.get_mut();
        let control = control.unwrap_or_else(PoisonError::into_inner);
        let _ = control.stream.get_ref().shutdown(Shutdown::Both);
        if let Some(thread) = self.thread.take() {
            let _ = thread.join();
        }
    }
}

struct Control {
    stream: BufReader<UnixStream>,
    /// The start of a line whose rest did not come in time.
    partial: Vec<u8>,
    /// Replies that did not come in time. They still arrive first.
    pending: usize,
}

impl Control {
    fn request(&mut self, request: &str) -> io::Result<Vec<String>> {
        if request.contains('\n') {
            return Err(io::ErrorKind::InvalidInput.into());
        }
        writeln!(self.stream.get_mut(), "18 {request}")?;
        self.pending += 1;
        let mut lines = Vec::new();
        loop {
            let line = self.line()?;
            // `18 REQUEST RESULT` ends a reply, dumps have more fields.
            let last = line.split(' ').count() <= 3;
            lines.push(line);
            if last {
                self.pending -= 1;
                if self.pending == 0 {
                    return Ok(lines);
                }
                lines.clear();
            }
        }
    }

    fn line(&mut self) -> io::Result<String> {
        self.stream.read_until(b'\n', &mut self.partial)?;
        if self.partial.pop() != Some(b'\n') {
            return Err(io::ErrorKind::UnexpectedEof.into());
        }
        let line = String::from_utf8_lossy(&self.partial).into_owned();
        self.partial.clear();
        Ok(line)
    }
}

fn parse_options(options: &str) -> Result<Config, String> {
    let mut config = Config::new();
    for (line, option) in (1..).zip(options.lines()) {
        if let Some(entry) = parse_line(option, Source::Cmdline { line }) {
            config.merge([entry.map_err(|e| e.to_string())?]);
        }
    }
    Ok(config)
}
