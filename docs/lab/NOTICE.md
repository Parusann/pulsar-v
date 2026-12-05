# CPU lab runtime notices

Pulsar-V and the original lab source are distributed under the repository’s
[MIT license](../../LICENSE).

The compiled WebAssembly model includes the Verilator simulation runtime,
copyright Wilson Snyder and contributors. The runtime is distributed here
under the [Artistic License 2.0](licenses/verilator-artistic-2.0.txt). The
build uses [Verilator at f7ce38dbc](https://github.com/verilator/verilator/tree/f7ce38dbc11b79539e6eaf5cb71cacf04b89987f)
from OSS CAD Suite. The lab's WebAssembly compatibility functions and
single-threaded build options are in [sim.cpp](../../lab/sim.cpp) and
[build_lab.sh](../../scripts/build_lab.sh).

The JavaScript loader and WebAssembly support code use
[Emscripten 4.0.21](https://github.com/emscripten-core/emscripten/tree/4.0.21).
Its [license and notices](licenses/emscripten.txt) and the linked runtime
licenses are included here.

- [musl libc](licenses/musl.txt)
- [libc++](licenses/libcxx.txt)
- [libc++abi](licenses/libcxxabi.txt)
- [compiler-rt](licenses/compiler-rt.txt)
