//! Makes pasting files from the other computer fast without slowing down the session.
//!
//! Windows reads a pasted file piece by piece and asks for the next piece only after it has the last one, so
//! every piece costs a round trip. This reads ahead meanwhile, in blocks small enough for the picture and the
//! mouse to get in between, and no faster than `file_pace` allows. The other computer sees ordinary requests.

use clipboard::ClipboardFile;
use hbb_common::bytes::BytesMut;
use std::collections::VecDeque;

const FILECONTENTS_RANGE: i32 = 2;
const CB_RESPONSE_OK: i32 = 1;
const CB_RESPONSE_FAIL: i32 = 2;
const MOST_AHEAD: usize = 8 * 1024 * 1024;

struct File {
    stream_id: i32,
    list_index: i32,
    have_clip_data_id: bool,
    clip_data_id: i32,
    /// Received, but not yet asked for by Windows.
    buffer: BytesMut,
    /// Where `buffer` starts in the file.
    position: u64,
    /// Blocks on their way, oldest first: the id of the request and its length.
    requested: VecDeque<(i32, usize)>,
    /// How much may be on its way at once. Grows with every full block, so a small file stays one request.
    window: usize,
    /// What Windows is waiting for.
    wanted: Option<usize>,
    /// How the file ended: with a short block, or with an error.
    end: Option<i32>,
}

impl File {
    fn on_its_way(&self) -> usize {
        self.requested.iter().map(|(_, len)| len).sum()
    }

    fn has_room(&self) -> bool {
        let on_its_way = self.on_its_way();
        let ahead = self.buffer.len() + on_its_way;
        self.end.is_none()
            && (on_its_way == 0 || on_its_way < self.window)
            && ahead < self.wanted.unwrap_or(0).max(MOST_AHEAD)
    }
}

#[derive(Default)]
pub struct PasteAhead {
    file: Option<File>,
    /// Windows counts its ids up from one, so negative ones cannot be mistaken for them.
    last_id: i32,
}

impl PasteAhead {
    /// Takes over what Windows asks the other computer for. Returns what has to be sent as it is.
    pub fn on_request(&mut self, clip: ClipboardFile) -> Option<ClipboardFile> {
        let ClipboardFile::FileContentsRequest {
            stream_id,
            list_index,
            dw_flags: FILECONTENTS_RANGE,
            n_position_low,
            n_position_high,
            cb_requested,
            have_clip_data_id,
            clip_data_id,
        } = clip
        else {
            return Some(clip);
        };
        let position = (n_position_high as u32 as u64) << 32 | n_position_low as u32 as u64;
        let continues = self.file.as_ref().is_some_and(|f| {
            f.stream_id == stream_id && f.position == position && f.wanted.is_none()
        });
        if !continues {
            self.file = Some(File {
                stream_id,
                list_index,
                have_clip_data_id,
                clip_data_id,
                buffer: Default::default(),
                position,
                requested: Default::default(),
                window: 0,
                wanted: None,
                end: None,
            });
        }
        if let Some(file) = self.file.as_mut() {
            file.wanted = Some(cb_requested.max(0) as usize);
        }
        None
    }

    /// Takes the blocks out of what the other computer sends. Returns what has to go to Windows as it is.
    pub fn on_response(&mut self, clip: ClipboardFile) -> Option<ClipboardFile> {
        let ClipboardFile::FileContentsResponse {
            msg_flags,
            stream_id: id,
            ref requested_data,
        } = clip
        else {
            return Some(clip);
        };
        if id >= 0 {
            return Some(clip);
        }
        let Some(file) = self.file.as_mut() else {
            return None;
        };
        // A block of a file that is no longer being read.
        if !file.requested.iter().any(|(requested, _)| *requested == id) {
            return None;
        }
        let Some((expected, len)) = file.requested.pop_front() else {
            return None;
        };
        crate::file_pace::on_not_sent(len.saturating_sub(requested_data.len()) as u64);
        if file.end.is_some() {
            return None;
        }
        if expected != id || msg_flags != CB_RESPONSE_OK || requested_data.len() > len {
            // One before it got lost, so what follows would end up in the wrong place.
            file.end = Some(CB_RESPONSE_FAIL);
            return None;
        }
        file.buffer.extend_from_slice(requested_data);
        if requested_data.len() < len {
            file.end = Some(CB_RESPONSE_OK);
        } else {
            file.window = (file.window.max(len) * 2).min(MOST_AHEAD);
        }
        None
    }

    /// Whether a block could be asked for as soon as the line has room.
    pub fn is_waiting(&self) -> bool {
        self.file.as_ref().is_some_and(|f| f.has_room())
    }

    /// The next block to ask the other computer for.
    pub fn next_request(&mut self) -> Option<ClipboardFile> {
        let file = self.file.as_mut().filter(|f| f.has_room())?;
        if !crate::file_pace::may_send() {
            return None;
        }
        let len = crate::file_pace::block();
        let position = file.position + (file.buffer.len() + file.on_its_way()) as u64;
        self.last_id = if self.last_id < 0 {
            self.last_id + 1
        } else {
            i32::MIN
        };
        if self.last_id == 0 {
            self.last_id = i32::MIN;
        }
        file.requested.push_back((self.last_id, len));
        crate::file_pace::on_sent(len as u64);
        Some(ClipboardFile::FileContentsRequest {
            stream_id: self.last_id,
            list_index: file.list_index,
            dw_flags: FILECONTENTS_RANGE,
            n_position_low: position as u32 as i32,
            n_position_high: (position >> 32) as u32 as i32,
            cb_requested: len as i32,
            have_clip_data_id: file.have_clip_data_id,
            clip_data_id: file.clip_data_id,
        })
    }

    /// The answer Windows is waiting for, once it is complete.
    pub fn answer(&mut self) -> Option<ClipboardFile> {
        let file = self.file.as_mut()?;
        let wanted = file.wanted?;
        let msg_flags = if file.buffer.len() >= wanted {
            CB_RESPONSE_OK
        } else {
            file.end?
        };
        let requested_data = if msg_flags == CB_RESPONSE_OK {
            file.buffer.split_to(wanted.min(file.buffer.len())).to_vec()
        } else {
            Vec::new()
        };
        file.wanted = None;
        file.position += requested_data.len() as u64;
        let stream_id = file.stream_id;
        if file.end.is_some() && (file.buffer.is_empty() || msg_flags != CB_RESPONSE_OK) {
            self.file = None;
        }
        Some(ClipboardFile::FileContentsResponse {
            msg_flags,
            stream_id,
            requested_data,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn request(stream_id: i32, position: usize, len: usize) -> ClipboardFile {
        ClipboardFile::FileContentsRequest {
            stream_id,
            list_index: 0,
            dw_flags: FILECONTENTS_RANGE,
            n_position_low: position as i32,
            n_position_high: 0,
            cb_requested: len as i32,
            have_clip_data_id: true,
            clip_data_id: 7,
        }
    }

    /// The other computer: answers one request from `file`.
    fn serve(file: &[u8], clip: ClipboardFile) -> ClipboardFile {
        let ClipboardFile::FileContentsRequest {
            stream_id,
            n_position_low,
            cb_requested,
            ..
        } = clip
        else {
            panic!("not a request");
        };
        let start = (n_position_low as usize).min(file.len());
        let end = (start + cb_requested as usize).min(file.len());
        ClipboardFile::FileContentsResponse {
            msg_flags: CB_RESPONSE_OK,
            stream_id,
            requested_data: file[start..end].to_vec(),
        }
    }

    /// Reads one piece like Windows does. Every round trip carries all requests that fit; returns the piece
    /// and how many round trips it took.
    fn read(
        paste: &mut PasteAhead,
        file: &[u8],
        stream_id: i32,
        position: usize,
        len: usize,
    ) -> (Vec<u8>, usize) {
        assert!(paste.on_request(request(stream_id, position, len)).is_none());
        for trips in 0..1000 {
            if let Some(ClipboardFile::FileContentsResponse {
                msg_flags,
                stream_id: answered,
                requested_data,
            }) = paste.answer()
            {
                assert_eq!((msg_flags, answered), (CB_RESPONSE_OK, stream_id));
                return (requested_data, trips);
            }
            let requests: Vec<_> = std::iter::from_fn(|| paste.next_request()).collect();
            for clip in requests {
                assert!(paste.on_response(serve(file, clip)).is_none());
            }
        }
        panic!("no answer");
    }

    #[test]
    fn a_pasted_file_arrives_whole_in_few_round_trips() {
        const PIECE: usize = 64 * 1024;
        let mut paste = PasteAhead::default();
        for (i, size) in [0, 1, PIECE - 1, PIECE, PIECE + 1, 300 * PIECE, 300 * PIECE + 5]
            .into_iter()
            .enumerate()
        {
            let file: Vec<u8> = (0..size).map(|n| (n / 7 + n % 251) as u8).collect();
            let (mut copied, mut trips) = (Vec::new(), 0);
            while copied.len() < size {
                let (piece, t) = read(&mut paste, &file, i as i32 + 1, copied.len(), PIECE);
                assert!(!piece.is_empty());
                copied.extend(piece);
                trips += t;
            }
            assert!(copied == file, "{size} bytes arrived differently");
            assert!(trips <= 20, "{size} bytes took {trips} round trips");
        }
    }

    #[test]
    fn a_lost_block_is_an_error_and_not_a_damaged_file() {
        let file = vec![1u8; 32 * 1024 * 1024];
        let mut paste = PasteAhead::default();
        read(&mut paste, &file, 1, 0, 1024 * 1024);
        assert!(paste
            .on_request(request(1, 1024 * 1024, 16 * 1024 * 1024))
            .is_none());
        let requests: Vec<_> = std::iter::from_fn(|| paste.next_request()).collect();
        assert!(requests.len() > 1);
        for clip in requests.into_iter().skip(1) {
            paste.on_response(serve(&file, clip));
        }
        assert!(matches!(
            paste.answer(),
            Some(ClipboardFile::FileContentsResponse {
                msg_flags: CB_RESPONSE_FAIL,
                stream_id: 1,
                ..
            })
        ));
    }
}
