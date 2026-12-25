OUT := ../../build
SIM := $(OUT)/fft_sim
CAPTURES := $(SIM)/project/fft_sim.sim/sim_1/behav/xsim
HOST := python3 host/fft.py
VIVADO_BIN ?= vivado
DEVICE ?= /dev/xdma0
FS ?= 1024000
TONE ?= 37000
AMPLITUDE ?= 0.75
SIGNAL := --fs $(FS) --tone $(TONE) --amplitude $(AMPLITUDE)
SECOND := --tone 183250 --amplitude 1

.PHONY: test replay preview sim bit run
test:
	python3 -m unittest discover -s host -v

replay:
	$(HOST) --source xsim --capture sim/sine37_xsim.bin --output $(OUT)/fft_replay

preview:
	$(HOST) --source reference --output $(OUT)/fft_preview $(SIGNAL)

sim:
	mkdir -p $(SIM)
	$(HOST) --emit-stimulus $(SIM)/input.hex $(SIGNAL)
	$(HOST) --emit-stimulus $(SIM)/fractional.hex $(SECOND)
	cd $(SIM) && "$(VIVADO_BIN)" -mode batch -source "$(CURDIR)/sim/run.tcl"
	grep -F 'PASS: FFT AXIS' $(SIM)/vivado.log
	$(HOST) --source xsim --capture $(CAPTURES)/fractional.bin $(SECOND) --output $(SIM)/fractional
	$(HOST) --source xsim --capture $(CAPTURES)/capture.bin --output $(SIM) $(SIGNAL)

bit:
	mkdir -p $(OUT)/fft_build
	cd $(OUT)/fft_build && "$(VIVADO_BIN)" -mode batch -source "$(CURDIR)/build.tcl"

run:
	$(HOST) --source xdma --device "$(DEVICE)" --output $(OUT)/fft_board $(SIGNAL)

.PHONY: tandem
tandem:
	mkdir -p $(OUT)/tandem
	cd $(OUT)/tandem && "$(VIVADO_BIN)" -mode batch -source "$(CURDIR)/tandem/ip.tcl" -log ip.log
	cd $(OUT)/tandem && "$(VIVADO_BIN)" -mode batch -source "$(CURDIR)/tandem/synth.tcl" -log synth.log
	cd $(OUT)/tandem && "$(VIVADO_BIN)" -mode batch -source "$(CURDIR)/tandem/route.tcl" -log route.log
	cd $(OUT)/tandem && sha256sum fft_tandem1.bit fft_tandem2.bit > SHA256SUMS

.PHONY: demo
demo: run
	$(HOST) --source xdma --device "$(DEVICE)" --tone 91000 --amplitude 0.25 --output $(OUT)/fft_board/quiet
	$(HOST) --source xdma --device "$(DEVICE)" $(SECOND) --output $(OUT)/fft_board/fractional
	$(HOST) --source xdma --device "$(DEVICE)" --tone 411000 --amplitude 0.9 --output $(OUT)/fft_board/high
