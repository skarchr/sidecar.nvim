std = "luajit"
max_line_length = 120
read_globals = {
    vim = {
        other_fields = true,
        -- Option and variable tables are meant to be assigned to.
        fields = {
            g = { read_only = false, other_fields = true },
            bo = { read_only = false, other_fields = true },
            wo = { read_only = false, other_fields = true },
        },
    },
}

files["spec/**/*.lua"] = {
    std = "+busted",
    globals = { "vim" },
}
