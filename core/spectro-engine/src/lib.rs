//! Coordination, worker threads, and transactions.

#![forbid(unsafe_code)]

pub mod coordinator;

pub mod file_state;

pub mod capture;
pub mod preflight;
mod store_worker;
