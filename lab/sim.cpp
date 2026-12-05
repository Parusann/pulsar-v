#include "Vlab_top.h"
#include "verilated.h"

#include <array>
#include <cstdint>
#include <memory>

#ifdef __EMSCRIPTEN__
#include <cerrno>
#include <pthread.h>
#include <sched.h>

// The single-threaded WebAssembly model has no host CPU affinity. Verilator
// probes these POSIX functions when it initializes its runtime.
extern "C" int pthread_getaffinity_np(pthread_t, size_t, cpu_set_t*) { return ENOSYS; }
extern "C" int pthread_setaffinity_np(pthread_t, size_t, const cpu_set_t*) { return ENOSYS; }
extern "C" int sched_getcpu() {
    errno = ENOSYS;
    return -1;
}
#endif

namespace {

constexpr uint32_t memory_base = 0x80000000;
constexpr uint32_t memory_bytes = 64 * 1024;
constexpr uint32_t ebreak = 0x00100073;

bool mapped(uint32_t address) {
    return address >= memory_base && address - memory_base < memory_bytes;
}

struct Simulation {
    VerilatedContext context;
    Vlab_top core;
    std::array<uint32_t, memory_bytes / 4> memory{};
    std::array<uint32_t, 31> frame{};
    uint32_t cycle = 0;

    static VerilatedContext* single_thread(VerilatedContext& context) {
        context.threads(1);
        return &context;
    }

    Simulation() : core(single_thread(context)) {}

    uint32_t& word(uint32_t address) {
        return memory[(address - memory_base) / 4];
    }

    uint32_t read(uint32_t address) {
        return mapped(address) ? word(address) : 0;
    }

    void tick() {
        core.clk_i = 0;
        core.eval();

        // Like the SystemVerilog testbench, both RAM ports sample at this edge
        // and publish their registered read data after the core has sampled it.
        const auto next_instruction = read(core.imem_addr_o);
        const uint32_t address = core.dmem_addr_o;
        const uint32_t strobe = core.dmem_wstrb_o;
        const bool load = core.dmem_re_o;
        const uint32_t next_data = read(address);
        const uint32_t write_data = core.dmem_wdata_o;

        core.clk_i = 1;
        core.eval();
        core.imem_rdata_i = next_instruction;
        core.dmem_rdata_i = next_data;
        if (strobe && mapped(address)) {
            uint32_t mask = 0;
            for (unsigned lane = 0; lane < 4; ++lane) {
                if (strobe & (1u << lane)) mask |= 0xffu << (8 * lane);
            }
            word(address) = (next_data & ~mask) | (write_data & mask);
        }
        core.eval();

        // ABI ordered to match the destructuring in docs/lab/simulate.mjs.
        frame = {
            ++cycle, core.imem_addr_o, core.decode_pc_o, core.execute_pc_o,
            core.memory_pc_o, core.writeback_pc_o, core.stage_valid_o,
            core.stall_o, core.redirect_o, core.redirect_pc_o, core.mispredict_o,
            core.forward_a_o, core.forward_b_o, core.forward_store_o, core.predict_taken_o,
            core.retire_valid_o, core.retire_pc_o, core.retire_instruction_o, core.retire_trap_o,
            core.retire_rd_o, core.retire_value_o, strobe, address,
            strobe ? read(address) : next_data, load, mapped(address),
            read(core.imem_addr_o), core.decode_word_o, core.execute_word_o,
            core.memory_word_o, core.writeback_word_o
        };
    }

    void reset(uint32_t length) {
        memory[length] = ebreak;
        core.rst_i = 1;
        core.imem_rdata_i = 0;
        core.dmem_rdata_i = 0;
        for (int i = 0; i < 5; ++i) tick();
        core.rst_i = 0;
        cycle = 0;
    }
};

std::unique_ptr<Simulation> sim;

}  // namespace

extern "C" {

void lab_init() {
    sim.reset();
    sim = std::make_unique<Simulation>();
}

uint32_t* lab_program() {
    return sim->memory.data();
}

int lab_reset(uint32_t word_count) {
    if (word_count == 0 || word_count > 128) return 0;
    sim->reset(word_count);
    return 1;
}

const uint32_t* lab_cycle() {
    sim->tick();
    return sim->frame.data();
}

}
