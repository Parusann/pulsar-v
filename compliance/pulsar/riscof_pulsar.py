"""riscof DUT plugin for the Pulsar-V pipelined core.

Each architecture test is cross-compiled against this plugin's env, converted
to a word-hex image, and executed on the Verilator-built tb_pipe simulator.
The testbench dumps the signature region when the test writes the exit MMIO
register (see env/model_test.h), and riscof diffs it against the sail
reference model's signature.

Environment overrides:
  PULSAR_SIM     path to the tb_pipe simulator binary (required)
  PULSAR_ELF2HEX path to elf2hex.py (required)
"""

import json
import logging
import os

import riscof.utils as utils
from riscof.pluginTemplate import pluginTemplate

logger = logging.getLogger()


class pulsar(pluginTemplate):
    __model__ = "pulsar"
    __version__ = "1.0"

    def __init__(self, *args, **kwargs):
        super().__init__(*args, **kwargs)
        config = kwargs.get("config")
        if config is None:
            raise SystemExit("config node for pulsar missing in config.ini")
        self.pluginpath = os.path.abspath(config["pluginpath"])
        self.isa_spec = os.path.abspath(config["ispec"])
        self.platform_spec = os.path.abspath(config["pspec"])
        self.target_run = config.get("target_run", "1") == "1"
        self.sim = os.environ.get("PULSAR_SIM")
        self.elf2hex = os.environ.get("PULSAR_ELF2HEX")
        if self.target_run and (not self.sim or not self.elf2hex):
            raise SystemExit("set PULSAR_SIM and PULSAR_ELF2HEX")

    def initialise(self, suite, work_dir, archtest_env):
        self.work_dir = work_dir
        self.suite_dir = suite
        # -mno-relax is required on an I-only target: with linker relaxation
        # enabled, alignment padding inside test code is emitted as 2-byte
        # c.nop fill, which a core without the C extension correctly traps on.
        self.compile_cmd = (
            "riscv-none-elf-gcc -march={0} -mabi=ilp32 -static -mcmodel=medany "
            "-fvisibility=hidden -nostdlib -nostartfiles -g -mno-relax "
            "-T " + self.pluginpath + "/env/link.ld "
            "-I " + self.pluginpath + "/env/ "
            "-I " + archtest_env + " {1} -o {2} {3}"
        )

    def build(self, isa_yaml, platform_yaml):
        ispec = utils.load_yaml(isa_yaml)["hart0"]
        self.xlen = "64" if 64 in ispec["supported_xlen"] else "32"
        isa = ispec["ISA"]
        march = "rv" + self.xlen
        for letter in "imafdc":
            if letter.upper() in isa.split("Z")[0]:
                march += letter
        # the framework's trap handlers use CSRs and fence.i
        march += "_zicsr_zifencei"
        self.march = march

    def runTests(self, testList):
        for testname in testList:
            testentry = testList[testname]
            test = testentry["test_path"]
            test_dir = testentry["work_dir"]
            elf = os.path.join(test_dir, "dut.elf")
            hexf = os.path.join(test_dir, "dut.hex")
            meta = os.path.join(test_dir, "dut.json")
            sig_file = os.path.join(test_dir, self.name[:-1] + ".signature")

            macros = " -D" + " -D".join(testentry["macros"])
            cmd = self.compile_cmd.format(self.march, test, elf, macros)
            utils.shellCommand(cmd).run(cwd=test_dir)

            if not self.target_run:
                continue

            utils.shellCommand(
                f"python3 {self.elf2hex} {elf} -o {hexf} --meta {meta}"
            ).run(cwd=test_dir)
            with open(meta) as f:
                symbols = json.load(f)
            run = (
                f"{self.sim} +hex={hexf} +signature={sig_file}"
                f" +sig_begin={symbols['begin_signature']:x}"
                f" +sig_end={symbols['end_signature']:x}"
                f" +max_cycles=8000000 > {os.path.join(test_dir, 'dut.log')}"
            )
            utils.shellCommand(run).run(cwd=test_dir)
