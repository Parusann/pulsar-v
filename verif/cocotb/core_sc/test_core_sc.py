"""Single-cycle core vs. the golden ISS on constrained-random programs.

The same program image runs on both; afterwards every architectural register
and every memory word the ISS wrote must match. Programs are poked straight
into the memory model during reset, so no files are involved.
"""

import random

import cocotb

from coretest import compare_with_iss
from proggen import gen_program


@cocotb.test()
async def random_programs_match_iss(dut):
    for seed in range(5):
        rng = random.Random(100 + seed)
        words = gen_program(rng)
        await compare_with_iss(dut, words, f"seed {seed}")
