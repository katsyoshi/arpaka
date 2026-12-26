# Changes from the Ruby 4.0 Actions, keyed by the shape of the rule. "@" stands
# for a mid-rule action. The action itself is keyed by the part of the rule
# before it and :midrule.
{"name" => "ruby-4.1",
 "source_tag" => "v4_1_0",
 "source_revision" => "149c31e378308005379fb8ccaf649426ebb7a5e1",
 "source_files" => {
   "parse.y" => "7b99f33b8a1e93283ecd325b9124e1bcb2ab28263ab464c06b06d6f7ff1428c5",
   "tool/id2token.rb" => "bf7eef9acc93fe2b5c9207f8c5b4e44670a0ba51ee87f0508d2297a5c71be714",
   "defs/id.def" => "5640c7987dd04c657471ad5d149abd8b8f5cd05de7a55ee347b006702623fd1d",
   "COPYING" => "4ebe48076b3ee165fbb9350aa8a9552f8043c8ed8a7edca2089133d33c1ea45f",
   "BSDL" => "36a9a6e7347214bbba599a412617204e65bff065dcbe5c46f5cb454c80de9eb0"
 },
 "runtime" => {
   # Older profiles represent `f(a: 1)` like `f({a: 1})`.
   "separate_keyword_arguments" => true
 },
 "rules" => {
   ["opt_call_args", ["args", "','", "assocs", "','"]] =>
     ["ported", "@builder.append_arguments($1, @builder.keyword_arguments($3))"],
   ["opt_call_args", ["assocs", "','"]] => ["ported", "[@builder.keyword_arguments($1)].freeze"],
   ["bodystmt", ["compstmt_stmts", "lex_ctxt", "opt_rescue", "k_else", "@", "compstmt_stmts", "opt_ensure"]] =>
     ["ported", "@builder.body_statement($1, $3, $6, $7)"],
   ["bodystmt", ["compstmt_stmts", "lex_ctxt", "opt_rescue", "opt_ensure"]] =>
     ["ported", "@builder.body_statement($1, $3, nil, $4)"],
   ["block_exits", []] => ["empty", "nil"],
   ["def_endless_method_endless_command", ["defn_head", "f_endless_args", "'='", "endless_command"]] =>
     ["ported", "@builder.def_node($1, $2, @builder.body_nodes($4))"],
   ["def_endless_method_endless_command", ["defs_head", "f_endless_args", "'='", "endless_command"]] =>
     ["ported", "@builder.singleton_method_node($1[0], $1[2], $2, @builder.body_nodes($4))"],
   ["def_endless_method_endless_arg", ["defn_head", "f_endless_args", "'='", "endless_arg"]] =>
     ["ported", "@builder.def_node($1, $2, @builder.body_nodes($4))"],
   ["def_endless_method_endless_arg", ["defs_head", "f_endless_args", "'='", "endless_arg"]] =>
     ["ported", "@builder.singleton_method_node($1[0], $1[2], $2, @builder.body_nodes($4))"],
   ["f_endless_args", ["f_opt_paren_args"]] => ["pass_through", "$1"],
   ["command", ["k_return_arg", "call_args"]] => ["ported", "@builder.control(:return, $2 || [])"],
   ["command", ["k_break_arg", "call_args"]] => ["ported", "@builder.control(:break, $2 || [])"],
   ["command", ["k_next_arg", "call_args"]] => ["ported", "@builder.control(:next, $2 || [])"],
   ["k_return_arg", ["k_return"]] => ["empty", "nil"],
   ["k_break_arg", ["keyword_break"]] => ["empty", "nil"],
   ["k_next_arg", ["keyword_next"]] => ["empty", "nil"],
   ["value_expr_block_command", ["block_command"]] => ["pass_through", "$1"],
   ["paren_args", ["'('", "value_expr_block_command", "rparen"]] => ["ported", "[$2].freeze"],
   ["splat", ["tSTAR", "arg_value"]] => ["ported", "@builder.splat($2)"],
   ["arg_splat", ["splat"]] => ["pass_through", "$1"],
   ["mrhs", ["args", "','", "splat"]] => ["ported", "@builder.append_arguments($1, $3)"],
   ["mrhs", ["splat"]] => ["ported", "[$1].freeze"],
   ["primary", ["k_class", "tLSHFT"], :midrule] => ["empty", "nil"],
   ["primary", ["k_class", "tLSHFT", "@", "expr_value"], :midrule] => ["ported", "@builder.begin_scope"],
   ["primary", ["k_class", "tLSHFT", "@", "expr_value", "@", "term", "bodystmt", "k_end"]] =>
     ["ported", "@builder.singleton_class_node($4, $7)"],
   ["k_for", ["keyword_for", "block_exits"]] => ["empty", "nil"],
   ["lambda", ["tLAMBDA", "@", "max_numparam", "numparam", "it_id", "block_exits", "f_larglist"], :midrule] =>
     ["empty", "nil"],
   ["lambda", ["tLAMBDA", "@", "max_numparam", "numparam", "it_id", "block_exits", "f_larglist", "@", "lambda_body"]] =>
     ["ported", "@builder.lambda_node($7, $9)"],
   ["block_call", ["block_call", "call_op2", "operation2", "command_args", "cmd_brace_block"]] =>
     ["ported", "@builder.block_call(@builder.receiver_call($1, $2, $3, $4), $5)"],
   ["brace_body", ["@", "max_numparam", "numparam", "it_id", "block_exits", "opt_block_param_def", "compstmt_stmts"]] =>
     ["ported", "@builder.block_body($6, $7, :brace)"],
   ["do_body", ["@", "max_numparam", "numparam", "it_id", "block_exits", "opt_block_param_def", "bodystmt"]] =>
     ["ported", "@builder.block_body($6, $7, :do)"],
   ["when_arg", ["arg_value"]] => ["pass_through", "$1"],
   ["match_args_when_arg_splat", ["when_arg"]] => ["ported", "[$1].freeze"],
   ["match_args_when_arg_splat", ["splat"]] => ["ported", "[$1].freeze"],
   ["match_args_when_arg_splat", ["match_args_when_arg_splat", "','", "when_arg"]] => ["ported", "($1 + [$3]).freeze"],
   ["match_args_when_arg_splat", ["match_args_when_arg_splat", "','", "splat"]] => ["ported", "($1 + [$3]).freeze"],
   ["case_body", ["k_when", "match_args_when_arg_splat", "then", "compstmt_stmts", "cases"]] =>
     ["ported", "@builder.case_chain(@builder.when_node($2, $4), $5)"],
   ["p_alt", ["p_alt", "'|'", "p_alt_begin", "p_expr_basic"]] =>
     ["ported", "@builder.pattern(:or, [@builder.pattern_value($1), @builder.pattern_value($4)])"],
   ["p_alt_begin", []] => ["empty", "nil"],
   ["match_args_arg_value_arg_splat", ["arg_value"]] => ["ported", "[$1].freeze"],
   ["match_args_arg_value_arg_splat", ["arg_splat"]] => ["ported", "[$1].freeze"],
   ["match_args_arg_value_arg_splat", ["match_args_arg_value_arg_splat", "','", "arg_value"]] =>
     ["ported", "($1 + [$3]).freeze"],
   ["match_args_arg_value_arg_splat", ["match_args_arg_value_arg_splat", "','", "arg_splat"]] =>
     ["ported", "($1 + [$3]).freeze"],
   ["exc_list", ["match_args_arg_value_arg_splat", "','", "arg_value"]] => ["ported", "($1 + [$3]).freeze"],
   ["exc_list", ["match_args_arg_value_arg_splat", "','", "splat"]] => ["ported", "($1 + [$3]).freeze"],
   ["exc_list", ["splat"]] => ["ported", "[$1].freeze"]
 }}
