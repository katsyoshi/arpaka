# Changes from the shared Actions, keyed by the shape of the rule as in
# profiles/ruby_4_1.rb. Releases of Ruby 4.0 have no comma after the last
# parameter of a method and no `&nil` parameter.
{"name" => "ruby-4.0",
 "source_tag" => "v4_0_10",
 "source_revision" => "a704b7cd95a42cc0cf5f307137bf3aac0285b915",
 "source_files" => {
   "parse.y" => "c06c3f7661a4373f593e0b87b4836205cfd3ceeaede6aa7ad15f94b169b0ddad",
   "tool/id2token.rb" => "bf7eef9acc93fe2b5c9207f8c5b4e44670a0ba51ee87f0508d2297a5c71be714",
   "defs/id.def" => "42af6c177b67f821434bc1dc28ed3bb9f811649c79f9930251afcc4ff8864938",
   "COPYING" => "4ebe48076b3ee165fbb9350aa8a9552f8043c8ed8a7edca2089133d33c1ea45f",
   "BSDL" => "36a9a6e7347214bbba599a412617204e65bff065dcbe5c46f5cb454c80de9eb0"
 },
 "runtime" => {},
 "rules" => {
   ["stmt", ["k_END", "allow_exits", "'{'", "compstmt_stmts", "'}'"]] => ["ported", "@builder.end_block($4)"],
   ["command", ["k_return_arg", "call_args"]] => ["ported", "@builder.control(:return, $2 || [])"],
   ["k_return_arg", ["k_return"]] => ["empty", "nil"],
   ["command", ["k_break_arg", "call_args"]] => ["ported", "@builder.control(:break, $2 || [])"],
   ["k_break_arg", ["keyword_break"]] => ["empty", "nil"],
   ["command", ["k_next_arg", "call_args"]] => ["ported", "@builder.control(:next, $2 || [])"],
   ["k_next_arg", ["keyword_next"]] => ["empty", "nil"],
   ["opt_f_block_arg", ["','", "f_block_arg"]] => ["pass_through", "$2"],
   ["opt_f_block_arg", ["none"]] => ["empty", "nil"],
   ["args_tail_basic_primary_value", ["f_kwarg_primary_value", "','", "f_kwrest", "opt_f_block_arg"]] =>
     ["ported", "@builder.parameter_list($1, $3, $4)"],
   ["args_tail_basic_primary_value", ["f_kwarg_primary_value", "opt_f_block_arg"]] =>
     ["ported", "@builder.parameter_list($1, $2)"],
   ["args_tail_basic_primary_value", ["f_any_kwrest", "opt_f_block_arg"]] =>
     ["ported", "@builder.parameter_list($1, $2)"],
   ["args_tail_basic_primary_value", ["f_block_arg"]] => ["pass_through", "$1"],
   ["block_args_tail", ["args_tail_basic_primary_value"]] => ["pass_through", "$1"],
   ["opt_args_tail_block_args_tail", ["','", "block_args_tail"]] => ["pass_through", "$2"],
   ["opt_args_tail_block_args_tail", []] => ["empty", "nil"],
   ["block_param", ["f_arg", "','", "f_opt_arg_primary_value", "','", "f_rest_arg", "opt_args_tail_block_args_tail"]] =>
     ["ported", "@builder.parameter_list(@builder.append_block_rest(@builder.parameter_list($1, $3), $5), $6)"],
   ["block_param", ["f_arg", "','", "f_opt_arg_primary_value", "','", "f_rest_arg", "','", "f_arg", "opt_args_tail_block_args_tail"]] =>
     ["ported", "@builder.parameter_list(@builder.append_block_rest(@builder.parameter_list($1, $3), $5, $7), $8)"],
   ["block_param", ["f_arg", "','", "f_opt_arg_primary_value", "opt_args_tail_block_args_tail"]] =>
     ["ported", "@builder.parameter_list($1, $3, $4)"],
   ["block_param", ["f_arg", "','", "f_opt_arg_primary_value", "','", "f_arg", "opt_args_tail_block_args_tail"]] =>
     ["ported", "@builder.parameter_list($1, $3, $5, $6)"],
   ["block_param", ["f_arg", "','", "f_rest_arg", "opt_args_tail_block_args_tail"]] =>
     ["ported", "@builder.parameter_list(@builder.append_block_rest($1, $3), $4)"],
   ["block_param", ["f_arg", "','", "f_rest_arg", "','", "f_arg", "opt_args_tail_block_args_tail"]] =>
     ["ported", "@builder.parameter_list(@builder.append_block_rest($1, $3, $5), $6)"],
   ["block_param", ["f_arg", "opt_args_tail_block_args_tail"]] => ["ported", "@builder.parameter_list($1, $2)"],
   ["block_param", ["f_opt_arg_primary_value", "','", "f_rest_arg", "opt_args_tail_block_args_tail"]] =>
     ["ported", "@builder.parameter_list(@builder.append_block_rest($1, $3), $4)"],
   ["block_param", ["f_opt_arg_primary_value", "','", "f_rest_arg", "','", "f_arg", "opt_args_tail_block_args_tail"]] =>
     ["ported", "@builder.parameter_list(@builder.append_block_rest($1, $3, $5), $6)"],
   ["block_param", ["f_opt_arg_primary_value", "opt_args_tail_block_args_tail"]] =>
     ["ported", "@builder.parameter_list($1, $2)"],
   ["block_param", ["f_opt_arg_primary_value", "','", "f_arg", "opt_args_tail_block_args_tail"]] =>
     ["ported", "@builder.parameter_list($1, $3, $4)"],
   ["block_param", ["f_rest_arg", "opt_args_tail_block_args_tail"]] =>
     ["ported", "(@builder.append_block_rest([], $1) + Array($2)).freeze"],
   ["block_param", ["f_rest_arg", "','", "f_arg", "opt_args_tail_block_args_tail"]] =>
     ["ported", "@builder.parameter_list(@builder.append_block_rest([], $1, $3), $4)"],
   ["block_param", ["block_args_tail"]] => ["ported", "@builder.parameter_list($1)"],
   ["args_tail_basic_arg_value", ["f_kwarg_arg_value", "','", "f_kwrest", "opt_f_block_arg"]] =>
     ["ported", "@builder.parameter_list($1, $3, $4)"],
   ["args_tail_basic_arg_value", ["f_kwarg_arg_value", "opt_f_block_arg"]] =>
     ["ported", "@builder.parameter_list($1, $2)"],
   ["args_tail_basic_arg_value", ["f_any_kwrest", "opt_f_block_arg"]] => ["ported", "@builder.parameter_list($1, $2)"],
   ["args_tail_basic_arg_value", ["f_block_arg"]] => ["pass_through", "$1"],
   ["args_tail", ["args_tail_basic_arg_value"]] => ["pass_through", "$1"],
   ["opt_args_tail_args_tail", ["','", "args_tail"]] => ["pass_through", "$2"],
   ["opt_args_tail_args_tail", []] => ["empty", "nil"],
   ["f_args", ["f_arg", "','", "f_opt_arg_arg_value", "','", "f_rest_arg", "opt_args_tail_args_tail"]] =>
     ["ported", "@builder.finish_method_parameters(@builder.parameter_list($1, $3, $5, $6))"],
   ["f_args", ["f_arg", "','", "f_opt_arg_arg_value", "','", "f_rest_arg", "','", "f_arg", "opt_args_tail_args_tail"]] =>
     ["ported", "@builder.finish_method_parameters(@builder.parameter_list($1, $3, $5, $7, $8))"],
   ["f_args", ["f_arg", "','", "f_opt_arg_arg_value", "opt_args_tail_args_tail"]] =>
     ["ported", "@builder.finish_method_parameters(@builder.parameter_list($1, $3, $4))"],
   ["f_args", ["f_arg", "','", "f_opt_arg_arg_value", "','", "f_arg", "opt_args_tail_args_tail"]] =>
     ["ported", "@builder.finish_method_parameters(@builder.parameter_list($1, $3, $5, $6))"],
   ["f_args", ["f_arg", "','", "f_rest_arg", "opt_args_tail_args_tail"]] =>
     ["ported", "@builder.finish_method_parameters(@builder.parameter_list($1, $3, $4))"],
   ["f_args", ["f_arg", "','", "f_rest_arg", "','", "f_arg", "opt_args_tail_args_tail"]] =>
     ["ported", "@builder.finish_method_parameters(@builder.parameter_list($1, $3, $5, $6))"],
   ["f_args", ["f_arg", "opt_args_tail_args_tail"]] =>
     ["ported", "@builder.finish_method_parameters(@builder.parameter_list($1, $2))"],
   ["f_args", ["f_opt_arg_arg_value", "','", "f_rest_arg", "opt_args_tail_args_tail"]] =>
     ["ported", "@builder.finish_method_parameters(@builder.parameter_list($1, $3, $4))"],
   ["f_args", ["f_opt_arg_arg_value", "','", "f_rest_arg", "','", "f_arg", "opt_args_tail_args_tail"]] =>
     ["ported", "@builder.finish_method_parameters(@builder.parameter_list($1, $3, $5, $6))"],
   ["f_args", ["f_opt_arg_arg_value", "opt_args_tail_args_tail"]] =>
     ["ported", "@builder.finish_method_parameters(@builder.parameter_list($1, $2))"],
   ["f_args", ["f_opt_arg_arg_value", "','", "f_arg", "opt_args_tail_args_tail"]] =>
     ["ported", "@builder.finish_method_parameters(@builder.parameter_list($1, $3, $4))"],
   ["f_args", ["f_rest_arg", "opt_args_tail_args_tail"]] =>
     ["ported", "@builder.finish_method_parameters(@builder.parameter_list($1, $2))"],
   ["f_args", ["f_rest_arg", "','", "f_arg", "opt_args_tail_args_tail"]] =>
     ["ported", "@builder.finish_method_parameters(@builder.parameter_list($1, $3, $4))"],
   ["f_args", ["args_tail"]] => ["ported", "@builder.finish_method_parameters(@builder.parameter_list($1))"],
   ["f_args", []] => ["ported", "@builder.finish_method_parameters(nil)"],
   ["f_larglist", ["'('", "f_args", "opt_bv_decl", "')'"]] => ["ported", "@builder.lambda_parameters($2, $3)"],
   ["f_larglist", ["f_args"]] => ["pass_through", "$1"],
   ["f_opt_paren_args", ["none"]] => ["empty", "nil"]
 }}
