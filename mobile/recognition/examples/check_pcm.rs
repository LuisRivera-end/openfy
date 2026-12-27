//! Manual smoke check for a short 16 kHz mono PCM16LE sample on stdin.
use std::io::{self, Read};

fn main() -> io::Result<()> {
    let mut raw = Vec::new();
    io::stdin().take(384001).read_to_end(&mut raw)?;
    if raw.len() % 2 != 0 {
        return Err(io::ErrorKind::InvalidData.into());
    }
    let samples: Vec<_> = raw
        .chunks_exact(2)
        .map(|bytes| i16::from_le_bytes([bytes[0], bytes[1]]))
        .collect();
    let uri = openfy_recognition::signature(&samples).ok_or(io::ErrorKind::InvalidData)?;
    println!("{uri}");
    Ok(())
}
