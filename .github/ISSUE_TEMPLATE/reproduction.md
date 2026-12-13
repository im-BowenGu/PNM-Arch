---
name: Reproduction report
about: Report a mismatch between a documented measurement and a local run
title: "repro: "
labels: ["reproduction"]
assignees: []
body:
  - type: markdown
    attributes:
      value: |
        Thanks for checking a result. Remove credentials, private paths, and
        personal data before posting. This repository publishes simulation,
        Yosys mapping, and nextpnr routed estimates, not board or silicon
        measurements.
  - type: input
    id: commit
    attributes:
      label: Commit
      description: Output of `git rev-parse HEAD`.
      placeholder: 40-character commit hash
    validations:
      required: true
  - type: textarea
    id: tools
    attributes:
      label: Tool versions
      description: Output of `iverilog -V`, `yosys -V`, `nextpnr-ice40 --version`, and `python3 --version`, plus OS and architecture.
      placeholder: |
        iverilog ...
        yosys ...
        nextpnr ...
        python3 ...
    validations:
      required: true
  - type: input
    id: command
    attributes:
      label: Command
      description: The exact command that produced the result.
      placeholder: make verify-full
    validations:
      required: true
  - type: textarea
    id: expected
    attributes:
      label: Expected result
      description: Quote the documented value and say where it appears (file and section or row).
    validations:
      required: true
  - type: textarea
    id: actual
    attributes:
      label: Actual result
      description: Paste the relevant report row or log excerpt. Redact absolute paths first.
    validations:
      required: true
  - type: textarea
    id: context
    attributes:
      label: Additional context
      description: Toolchain overrides, Nix vs host tools, or anything else that could explain the difference.
    validations:
      required: false
