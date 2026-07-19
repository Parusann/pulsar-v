#!/usr/bin/env bash
# Install the full open-source EDA + RISC-V toolchain into $HOME (no system packages
# required beyond python3/gcc/curl/git). Safe to re-run; each step is skipped when
# its install directory already exists.
#
#   oss-cad-suite : Yosys, nextpnr-ecp5, Icarus Verilog, Verilator, SymbiYosys + solvers
#   xpack gcc     : riscv-none-elf-gcc cross compiler (rv32i)
#   verible       : SystemVerilog linter/formatter
#   sail-riscv    : golden reference simulator for riscof compliance (prebuilt binary)
#   python venv   : cocotb, riscof, matplotlib, pyelftools, vcdvcd
#   repos         : riscv-tests (+env), riscv-formal
#
# After install, `source ~/pulsar_env.sh` puts everything on PATH.
set -u

step() { echo "=== [$(date +%H:%M:%S)] $*"; }

latest_asset() { # repo, python-regex over asset name -> browser_download_url
  curl -s "https://api.github.com/repos/$1/releases/latest" | python3 -c "
import json,sys,re
rel=json.load(sys.stdin)
pat=re.compile(sys.argv[1])
for a in rel.get('assets',[]):
    if pat.search(a['name']):
        print(a['browser_download_url']); break
" "$2"
}

fetch_tar() { # url, marker_dir
  local url="$1" marker="$2" tmp
  [ -e "$marker" ] && { step "skip $marker (exists)"; return 0; }
  tmp="$HOME/$(basename "$url")"
  step "download $(basename "$url")"
  curl -sSL -o "$tmp" "$url" && tar -xf "$tmp" -C "$HOME" && rm -f "$tmp"
}

install_oss_cad() {
  local url; url=$(latest_asset "YosysHQ/oss-cad-suite-build" 'linux-x64.*\.tgz$')
  [ -n "$url" ] || { echo "FAIL oss-cad url"; return 1; }
  fetch_tar "$url" "$HOME/oss-cad-suite"
  "$HOME/oss-cad-suite/bin/yosys" --version && step "oss-cad-suite OK"
}

install_xpack_gcc() {
  local url; url=$(latest_asset "xpack-dev-tools/riscv-none-elf-gcc-xpack" 'linux-x64\.tar\.gz$')
  [ -n "$url" ] || { echo "FAIL xpack url"; return 1; }
  fetch_tar "$url" "$HOME/riscv-gcc"
  [ -e "$HOME/riscv-gcc" ] || ln -sfn "$HOME"/xpack-riscv-none-elf-gcc-* "$HOME/riscv-gcc"
  "$HOME/riscv-gcc/bin/riscv-none-elf-gcc" --version | head -1 && step "xpack gcc OK"
}

install_verible() {
  local url; url=$(latest_asset "chipsalliance/verible" 'linux-static-x86_64\.tar\.gz$')
  [ -n "$url" ] || { echo "FAIL verible url"; return 1; }
  fetch_tar "$url" "$HOME/verible"
  [ -e "$HOME/verible" ] || ln -sfn "$HOME"/verible-v* "$HOME/verible"
  "$HOME/verible/bin/verible-verilog-lint" --version | head -1 && step "verible OK"
}

install_sail() {
  [ -e "$HOME/sail-riscv" ] && { step "skip sail"; return 0; }
  local url; url=$(latest_asset "riscv/sail-riscv" '[Ll]inux.*(x86_64|amd64)')
  if [ -z "$url" ]; then echo "SAIL_BINARY_NONE (no linux asset in latest release)"; return 0; fi
  mkdir -p "$HOME/sail-riscv"
  local tmp="$HOME/sail-dl.$(basename "$url")"
  curl -sSL -o "$tmp" "$url"
  case "$tmp" in
    *.tar.gz|*.tgz) tar -xf "$tmp" -C "$HOME/sail-riscv" ;;
    *.zip) python3 -c "import zipfile,sys; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])" "$tmp" "$HOME/sail-riscv" ;;
    *) mv "$tmp" "$HOME/sail-riscv/riscv_sim_rv32"; chmod +x "$HOME/sail-riscv/riscv_sim_rv32" ;;
  esac
  rm -f "$tmp"
  find "$HOME/sail-riscv" -type f -name '*riscv*sim*' -exec chmod +x {} \; -print | head -5
  step "sail asset fetched"
}

install_venv() {
  [ -e "$HOME/pv-venv/bin/activate" ] && { step "skip venv"; return 0; }
  python3 -m venv "$HOME/pv-venv" 2>/dev/null || {
    step "venv failed; installing python3-venv"
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq && apt-get install -y -qq python3-venv
    python3 -m venv "$HOME/pv-venv"
  }
  "$HOME/pv-venv/bin/pip" -q install --upgrade pip
  "$HOME/pv-venv/bin/pip" -q install cocotb riscof matplotlib pyelftools vcdvcd pytest
  "$HOME/pv-venv/bin/python" -c "import cocotb, riscof; print('cocotb', cocotb.__version__)"
  step "venv OK"
}

install_distro_iverilog() {
  # cocotb's VPI library links the system libpython, which requires a
  # glibc-matched simulator: the distro Icarus build, not the oss-cad-suite one
  # (the oss-cad bundle ships its own older glibc). Plain testbenches and all
  # other tools still come from oss-cad-suite.
  command -v /usr/bin/iverilog >/dev/null && { step "skip distro iverilog"; return 0; }
  if [ "$(id -u)" = 0 ]; then
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq && apt-get install -y -qq iverilog && step "distro iverilog OK"
  else
    sudo -n apt-get install -y iverilog || \
      echo "NOTE: install a distro iverilog manually; cocotb needs a glibc-matched simulator"
  fi
}

clone_repos() {
  [ -e "$HOME/riscv-tests" ] || git clone -q --depth 1 --recurse-submodules --shallow-submodules \
      https://github.com/riscv-software-src/riscv-tests "$HOME/riscv-tests"
  [ -e "$HOME/riscv-formal" ] || git clone -q --depth 1 https://github.com/YosysHQ/riscv-formal "$HOME/riscv-formal"
  step "repos OK"
}

write_env() {
  cat > "$HOME/pulsar_env.sh" <<'EOF'
source "$HOME/oss-cad-suite/environment"
export PATH="$HOME/riscv-gcc/bin:$HOME/verible/bin:$PATH"
source "$HOME/pv-venv/bin/activate"
EOF
  step "wrote ~/pulsar_env.sh"
}

install_distro_iverilog   # sequential: apt cannot run concurrently with itself
install_oss_cad & P1=$!
install_xpack_gcc & P2=$!
install_verible & P3=$!
install_sail & P4=$!
install_venv & P5=$!
clone_repos & P6=$!
FAIL=0
for p in $P1 $P2 $P3 $P4 $P5 $P6; do wait "$p" || FAIL=1; done
write_env
step "SETUP_DONE fail=$FAIL"
