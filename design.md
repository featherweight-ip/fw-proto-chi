# Bottom-up / Top-down design abstraction

This project is the beginning of a journey. We've been playing with
SystemVerilog as a design abstraction, with transactors too. We've 
been playing with applications -- formal, synthesis. We'll explore
those things more, starting with a set of protocol transactors and
APIs.

- Implement TLM test models first
- Test back-to-back
- API controls transactors
- Create transactors
- Tests are still valid due to API use
- Scoreboard (?) is TLM
- Perhaps we can prove something already via a formal scoreboard

## Needs
- fw-hdl+zuspec: interface / mirror concept
  - pair of import / export APIs
  - Interface calls import, provides export ; Mirror provides imports, calls export
- interface with config port?
  - pure modeling
  - way for device to inform interconnect of its utilization
  - uart_tx with tx parameters
  - uart_rx with rx parameters
  - Marked as config provider or consumer

## Opportunities
- transaction-level formal properties
- transaction-level covergroups
- transactors for cocotb
- Project structure
- Include lint
- CI
