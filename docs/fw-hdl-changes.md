# fw-hdl changes made for fw-proto-chi

This is a running record of what fw-proto-chi has added to fw-hdl, so the
changes can be reviewed and upstreamed together. Newest first.

**Committed and pushed** as fw-hdl `d5d17c1` ("Add fw_socket/fw_mirror
bidirectional binding and fw_root restart", 2026-10-12), on top of
`038cb21`. Everything below is in that commit; a plain `ivpm update` now
fetches it. The last change before committing reworded the socket/mirror
macro comment in `src/fw_hdl_macros.svh` to NaturalDocs `~code~` markup:
the backticks had broken fw-hdl's `-W` docs build.

[`fw-hdl.patch`](fw-hdl.patch) is the same change as a patch against
`038cb21`, kept for review.

## 3. `fw_root` restart, and the `elaborated` flag (2026-10-11)

Design §3.7 R3. A reset in mid-run now tears down the whole class tree and
reset release builds a fresh one. Before this, `fw_root` printed
`TODO: kill root` / `TODO: Create root`, and the old tree's processes kept
running.

| File | Change |
|---|---|
| `src/fw_component_root.svh` | `elaborated` (bit): set once build and connect are done, just before the run phase, so a testbench waits on it rather than on time. `start()` now waits for a kill request after `do_run()` and then runs `disable fork`, which ends every `run()` and everything those processes forked. `kill()` sets the request and returns after a `#0` |
| `src/fw_root.sv` | The two `TODO` `$display`s are removed, and comments explain the restart |
| `tests/root_restart/` | **New test** `root_restart.root-restart`. A reset in mid-run stops the old tree's `run()` and a process that `run()` forked. Reset release builds a new root object, which becomes `elaborated` and runs from zero, and the old tree stays dead |
| `flow.yaml` | Test and fragment registered |

**Why `disable fork` and not `process::kill()`.** Under Verilator 5.052,
calling `kill()` on the process running `start()` leaves the processes forked
beneath it running. The new test failed exactly that way before the change.
`disable fork` is defined by the LRM to end all descendants, and Verilator
honours it.

**Verified:**
- `root_restart` passes.
- Every fw-hdl test that builds directly from its own sources passes:
  `blinky`, `clock_domain`, `dbg_filter`, `dbg_listener`, `dbg_op`,
  `dbg_smoke`, `intf_pc`, `put_proto`, the `reg_*` tests, `root_param` and
  `socket`.
- `dbg_reg`, `dbg_sched` and `dbg_struct` behave identically with and without
  the change.
- `rv_proto` fails to build in a direct build on the baseline too, so it is
  not affected.

## 2. Socket/mirror as ONE bind-map endpoint (2026-10-11)

Design §3.2: "the bind map should show them as one entry".

| File | Change |
|---|---|
| `src/fw_component.svh` | New `remove_bindable(b)`. A composite endpoint registers itself and withdraws the parts it is made of |
| `src/fw_socket.svh` | Both classes implement `fw_dbg_bindable`: role `socket` or `mirror`, provider = the peer's full path (`^<outer>` after `connect_up`), resolved = `t` bound. They withdraw their inner `.i` port and `.e` export from the map. New `full_name()` |
| `tests/socket/socket_tb.sv` | Checks the JSON bind map: one entry per side, each naming its peer, the `connect_up` forward, and none of the `.i`/`.e` internals |

The map now reads, for example:

```
a
  socket lnk -> socket_tb.u_root.unnamedblk1.b.lnk
b
  mirror lnk -> socket_tb.u_root.unnamedblk1.a.lnk
```

## 1. `fw_socket` / `fw_mirror`: the bidirectional link pair (2026-10-11)

This is design §3; you approved it as decision 1 on 2026-10-11. It started
staged in fw-proto-chi `src/fw_ext/` and moved here unchanged.

| File | Change |
|---|---|
| `src/fw_socket.svh` | **New.** `fw_socket #(I, E)` calls `I`, provides `E`; `fw_mirror #(I, E)` calls `E`, provides `I`. Each holds an `fw_port` and an `fw_export` and resolves `t` in `do_connect()`, failing by name if unbound. Methods: `connect(peer)` (either side), `connect_up(outer)` (hierarchical), `set_imp()` |
| `src/fw_hdl_pkg.sv` | Includes `fw_socket.svh` after `fw_component_root_param.svh` |
| `src/fw_hdl_macros.svh` | **Added macros:** `` `FW_SOCKET_IMP_BEGIN/END(I, E, IMP, NAME) ``, `` `FW_MIRROR_IMP_BEGIN/END(I, E, IMP, NAME) `` (stamp a socket/mirror that is also its own inbound imp, as the `` `FW_*_IMP `` macros do for exports), `` `fw_root_bind_socket(ep, if_path, bridge_t) ``, `` `fw_root_bind_mirror(ep, if_path, bridge_t) `` |
| `tests/socket/socket_tb.sv`, `tests/socket/flow.yaml` | **New test** `socket.socket`. Covers peer bind from either side, `connect_up`, and calls in both directions. `-DNEG_SOCK_SOCK` / `-DNEG_MISMATCH` show socket-to-socket and swapped-`<I, E>` binds rejected at compile time |
| `flow.yaml` | `socket.socket` added to `tests`; fragment `tests/socket/flow.yaml` added |

**Verified (Verilator 5.052):**
- `socket_tb` passes.
- Both negative builds fail to compile, as intended.
- The existing `intf_pc`, `clock_domain` and `put_proto` tests still pass,
  built directly against the modified kernel.
- fw-proto-chi's suites pass on it (4 of 4 cells).

**Not verified:** fw-hdl's own `dfm run tests`. It doesn't load in the fw-hdl
checkout's environment with or without this change: `fw.hdl.spl` and
`project.spl.utils` are not resolvable there. That is pre-existing and
unrelated.

**Not done yet** (design §3.5, §3.2):
- the optional `compatible(peer)` hook for link configuration;
- `fw_monitor`;
- fw-hdl skill and docs pages for the new construct.

(The single bind-map entry and the `fw_root` restart are done: entries 2 and
3.)
