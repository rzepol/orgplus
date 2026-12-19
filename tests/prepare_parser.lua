-- SPDX-License-Identifier: GPL-3.0-or-later
-- Parent processes resolve the parser once. Children keep independent XDG
-- directories and inherit just the absolute path to the chosen library.
local root = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')
vim.opt.rtp:prepend(root)
local parser = require('orgplus.parser')
parser.configure({ path = vim.env.ORGPLUS_TEST_PARSER, source = vim.env.ORGPLUS_TEST_GRAMMAR })
parser.install()
vim.env.ORGPLUS_TEST_PARSER = assert(parser.status().path)
