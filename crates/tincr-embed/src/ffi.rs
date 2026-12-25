//! See `include/tincr.h`.

#![expect(unsafe_code, reason = "C interface")]

use std::ffi::{CStr, CString, OsStr, c_char, c_int, c_void};
use std::os::fd::{FromRawFd, OwnedFd};
use std::os::unix::ffi::OsStrExt;
use std::path::Path;
use std::ptr;

use crate::{Daemon, join, set_log};

struct Context(*mut c_void);

// SAFETY: the caller of the C function promises that its callback may run
// on other threads.
unsafe impl Send for Context {}

impl Context {
    // A method, so that closures capture the whole struct and are `Send`.
    const fn get(&self) -> *mut c_void {
        self.0
    }
}

/// # Safety
/// `s` is a valid C string for as long as the result is used.
unsafe fn text<'a>(s: *const c_char) -> &'a CStr {
    // SAFETY: as above.
    unsafe { CStr::from_ptr(s) }
}

/// # Safety
/// As [`text`].
unsafe fn path<'a>(s: *const c_char) -> &'a Path {
    // SAFETY: as above.
    Path::new(OsStr::from_bytes(unsafe { text(s) }.to_bytes()))
}

fn c_string(s: &str) -> CString {
    CString::new(s.replace('\0', " ")).unwrap_or_default()
}

/// # Safety
/// `error` is null or can be written.
unsafe fn report(error: *mut *mut c_char, message: &str) {
    if !error.is_null() {
        // SAFETY: as above.
        unsafe { *error = c_string(message).into_raw() };
    }
}

/// # Safety
/// See `tincr.h`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tincr_set_log(
    log: extern "C" fn(*mut c_void, *const c_char),
    context: *mut c_void,
) {
    let context = Context(context);
    set_log(move |line| log(context.get(), c_string(line).as_ptr()));
}

/// # Safety
/// See `tincr.h`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tincr_start(
    dir: *const c_char,
    tunnel: c_int,
    options: *const c_char,
    exited: extern "C" fn(*mut c_void),
    context: *mut c_void,
    error: *mut *mut c_char,
) -> *mut Daemon {
    let context = Context(context);
    // SAFETY: the caller hands over `tunnel` and passes valid strings.
    let (tunnel, dir, options) =
        unsafe { (OwnedFd::from_raw_fd(tunnel), path(dir), text(options)) };
    let exited = move || exited(context.get());
    match Daemon::start(dir, tunnel, &options.to_string_lossy(), exited) {
        Ok(daemon) => Box::into_raw(Box::new(daemon)),
        Err(e) => {
            // SAFETY: from the caller.
            unsafe { report(error, &e) };
            ptr::null_mut()
        }
    }
}

/// # Safety
/// See `tincr.h`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tincr_request(
    daemon: *const Daemon,
    request: *const c_char,
) -> *mut c_char {
    // SAFETY: the caller has not stopped `daemon` yet.
    let (daemon, request) = unsafe { (&*daemon, text(request)) };
    match daemon.request(&request.to_string_lossy()) {
        Ok(lines) => c_string(&lines.join("\n")).into_raw(),
        Err(_) => ptr::null_mut(),
    }
}

/// # Safety
/// See `tincr.h`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tincr_stop(daemon: *mut Daemon) {
    // SAFETY: comes from `tincr_start`, and the caller does not use it again.
    drop(unsafe { Box::from_raw(daemon) });
}

/// # Safety
/// See `tincr.h`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tincr_join(
    dir: *const c_char,
    url: *const c_char,
    error: *mut *mut c_char,
) -> c_int {
    // SAFETY: the caller passes valid strings.
    let (dir, url) = unsafe { (path(dir), text(url)) };
    match join(dir, &url.to_string_lossy()) {
        Ok(()) => 0,
        Err(e) => {
            // SAFETY: from the caller.
            unsafe { report(error, &e.to_string()) };
            e.exit_status().into()
        }
    }
}

/// # Safety
/// See `tincr.h`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tincr_free(string: *mut c_char) {
    if !string.is_null() {
        // SAFETY: made by `into_raw` above.
        drop(unsafe { CString::from_raw(string) });
    }
}
