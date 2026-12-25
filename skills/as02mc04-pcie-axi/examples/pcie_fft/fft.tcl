create_ip -name xfft -vendor xilinx.com -library ip -version 9.1 -module_name fft1024
set_property -dict [list \
    CONFIG.transform_length 1024 CONFIG.implementation_options pipelined_streaming_io \
    CONFIG.data_format fixed_point CONFIG.input_width 16 CONFIG.phase_factor_width 24 \
    CONFIG.scaling_options unscaled CONFIG.output_ordering natural_order \
    CONFIG.throttle_scheme nonrealtime CONFIG.aresetn true \
] [get_ips fft1024]
generate_target all [get_ips fft1024]
