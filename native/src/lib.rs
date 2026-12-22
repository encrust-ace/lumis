//! C ABI stub for Lumis native DSP & DDP packetization.
//!
//! Loaded optionally by `lib/core/engine/native_dsp.dart` via `dart:ffi`.

pub const LUMIS_DSP_ABI_VERSION: u32 = 1;

#[no_mangle]
pub extern "C" fn lumis_dsp_abi_version() -> u32 {
    LUMIS_DSP_ABI_VERSION
}

/// Renders a solid RGB frame into `out_ptr` (`pixel_count * 3` bytes).
///
/// # Safety
/// Caller must ensure `out_ptr` is valid for writes of at least
/// `pixel_count * 3` bytes.
#[no_mangle]
pub unsafe extern "C" fn lumis_render_solid(
    out_ptr: *mut u8,
    pixel_count: usize,
    r: u8,
    g: u8,
    b: u8,
) {
    if out_ptr.is_null() {
        return;
    }
    let slice = std::slice::from_raw_parts_mut(out_ptr, pixel_count * 3);
    for chunk in slice.chunks_exact_mut(3) {
        chunk[0] = r;
        chunk[1] = g;
        chunk[2] = b;
    }
}

/// Computes root-mean-square energy (0.0..=1.0) over mono f32 PCM samples.
///
/// # Safety
/// Caller must ensure `samples_ptr` is valid for reads of `len` elements.
#[no_mangle]
pub unsafe extern "C" fn lumis_compute_rms(samples_ptr: *const f32, len: usize) -> f32 {
    if samples_ptr.is_null() || len == 0 {
        return 0.0;
    }
    let samples = std::slice::from_raw_parts(samples_ptr, len);
    let sum_sq: f32 = samples.iter().map(|s| s * s).sum();
    (sum_sq / len as f32).sqrt().clamp(0.0, 1.0)
}
