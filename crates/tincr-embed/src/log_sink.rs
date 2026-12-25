use std::io;
use std::sync::{Mutex, Once, PoisonError};

use env_logger::Target;
use log::LevelFilter;

type Sink = Box<dyn Fn(&str) + Send>;

static SINK: Mutex<Option<Sink>> = Mutex::new(None);

/// Sends the log of everything in this process to `sink`, line by line,
/// instead of an earlier one.
pub fn set_log(sink: impl Fn(&str) + Send + 'static) {
    static INIT: Once = Once::new();
    *SINK.lock().unwrap_or_else(PoisonError::into_inner) = Some(Box::new(sink));
    INIT.call_once(|| {
        let logger = env_logger::Builder::new()
            .filter_level(LevelFilter::Trace)
            .target(Target::Pipe(Box::new(Writer)))
            .build();
        tincd::log_tap::init(logger, LevelFilter::Info);
    });
}

struct Writer;

impl io::Write for Writer {
    fn write(&mut self, record: &[u8]) -> io::Result<usize> {
        if let Some(sink) = &*SINK.lock().unwrap_or_else(PoisonError::into_inner) {
            String::from_utf8_lossy(record).lines().for_each(sink);
        }
        Ok(record.len())
    }

    fn flush(&mut self) -> io::Result<()> {
        Ok(())
    }
}
