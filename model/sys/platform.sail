// =======================================================================================
// This Sail RISC-V architecture model, comprising all files and
// directories except where otherwise noted is subject the BSD
// two-clause license in the LICENSE file.
//
// SPDX-License-Identifier: BSD-2-Clause
// =======================================================================================

// Platform-specific definitions, and basic MMIO devices.

// Current constraints on this implementation are:
// - it cannot access memory directly, but instead provides definitions for the physical memory model
// - it can access system register state, needed to manipulate interrupt bits
// - it relies on externs to get platform address information and doesn't hardcode them

// Location of HTIF (Host Target InterFace) tohost port. None if not enabled.
// This is used for console output and signalling the end of tests.
register htif_tohost_base : option(physaddrbits) = None()
let htif_tohost_size = 8
// This is called externally. bits(64) is used because it's easier to deal with from C.
function enable_htif(tohost_addr : bits(64)) -> unit = htif_tohost_base = Some(trunc(tohost_addr))

private function within_sig forall 'n, 0 < 'n <= max_mem_access . (Physaddr(addr) : physaddr, width : int('n)) -> bool = {
  if not(plat_have_sig) then return false;

  let addr_int = unsigned(addr);
  let sig_base_int = unsigned(plat_sig_base);
  let sig_size_int = unsigned(plat_sig_size);
    sig_base_int <= addr_int
  & (addr_int + sizeof('n)) <= (sig_base_int + sig_size_int)
}

// CLINT (Core Local Interruptor), based on Spike.

val clint_get_mtime = pure {cpp: "clint_get_mtime"} : unit -> bits(64)
function clint_get_mtime() = zeros()

val clint_get_hart_mtimecmp = pure {cpp: "clint_get_hart_mtimecmp"} : unit -> bits(64)
function clint_get_hart_mtimecmp() = zeros()

val clint_machine_software_interrupt_pending = pure {cpp: "clint_machine_software_interrupt_pending"} : unit -> bool
function clint_machine_software_interrupt_pending() = false

val clint_tick_clock = pure {cpp: "clint_tick_clock"} : unit -> unit
function clint_tick_clock() = ()

// Counters and timers are affected by Smcntrpmf (and the forthcoming Sdext extension).

function should_inc_mcycle(priv : Privilege) -> bool =
  mcountinhibit[CY] == 0b0 & counter_priv_filter_bit(mcyclecfg, priv) == 0b0

function should_inc_minstret(priv : Privilege) -> bool =
  mcountinhibit[IR] == 0b0 & counter_priv_filter_bit(minstretcfg, priv) == 0b0

// HTIF

val htif_done = pure {cpp: "htif_done"} : unit -> bool
function htif_done(_) = false

val htif_exit_code = pure {cpp: "htif_exit_code"} : unit -> bits(64)
function htif_exit_code(_) = zeros()

// Platform MMIO interface

val within_platform_mmio = pure {cpp: "within_platform_mmio"} : forall 'n, 0 < 'n <= 8 . (
  physaddrbits,
  int('n),
) -> bool
function within_platform_mmio(_, _) = false

val platform_mmio_read = impure {cpp: "platform_mmio_read"} : forall 'n, 0 < 'n <= 8. (
  /* hartid */ xlenbits,
  physaddrbits,
  int('n)
) -> (bool, bits(8 * 'n))

function platform_mmio_read(_, _, width) = (false, zeros() : bits(8 * 'n))

val platform_mmio_write = impure {cpp: "platform_mmio_write"} : forall 'n, 0 < 'n <= 8 . (
  /* hartid */ xlenbits,
  physaddrbits,
  int('n),
  bits(8 * 'n)
) -> bool
function platform_mmio_write(_, _, _, _) = false

// Top-level MMIO dispatch

function within_mmio forall 'n, 0 < 'n <= max_mem_access . (paddr : physaddr, width : int('n)) -> bool =
  if get_config_rvfi() | width > 8
  then false
  else {
    let Physaddr(addr) = paddr;
    within_sig(paddr, width) | within_platform_mmio(addr, width)
  }

function mmio_read forall 'n, 0 < 'n <= max_mem_access . (access : MemoryAccessType(mem_payload), paddr : physaddr, width : int('n)) -> MemoryOpResult(bits(8 * 'n)) =
  if width > 8
  then Err(paddr, accessFaultFromAccessType(access))
  else if within_sig(paddr, width)
  then sig_load(access, paddr, width)
  else {
    let Physaddr(addr) = paddr;
    let (success, data) = platform_mmio_read(mhartid, addr, width);
    if success then Ok(data) else Err(paddr, accessFaultFromAccessType(access))
  }

function mmio_write forall 'n, 0 < 'n <= max_mem_access . (paddr : physaddr, width : int('n), data: bits(8 * 'n)) -> MemoryOpResult(bool) =
  if width > 8
  then Err(paddr, E_SAMO_Access_Fault())
  else if within_sig(paddr, width)
  then sig_store(paddr, width, data)
  else {
    let Physaddr(addr) = paddr;
    let success = platform_mmio_write(mhartid, addr, width, data);
    if success then Ok(true) else Err(paddr, E_SAMO_Access_Fault())
  }
