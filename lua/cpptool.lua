local ok_parsers, parsers = pcall(require, 'nvim-treesitter.parsers')
local utils = require('utils')

local function ts_get_node_text(node, bufnr)
    if not node then
        return nil
    end

    if vim.treesitter and vim.treesitter.get_node_text then
        local ok, text = pcall(vim.treesitter.get_node_text, node, bufnr)
        if ok then
            return text
        end
    end

    if vim.treesitter and vim.treesitter.query and vim.treesitter.query.get_node_text then
        local ok, text = pcall(vim.treesitter.query.get_node_text, node, bufnr)
        if ok then
            return text
        end
    end

    return nil
end


local function get_ts_parser(bufnr, lang)
    -- Prefer the core Neovim helper when available (Neovim >= 0.10)
    if vim.treesitter and vim.treesitter.get_parser then
        local ok, parser = pcall(vim.treesitter.get_parser, bufnr, lang)
        if ok then
            return parser
        end
    end

    if ok_parsers and type(parsers) == "table" and type(parsers.get_parser) == "function" then
        local ok, parser = pcall(parsers.get_parser, bufnr, lang)
        if ok then
            return parser
        end
    end

    return nil
end


-- ===========================create file=====================================================

local function _cf(file_name, file_type, path)
    local file
    local str
    if utils.hasfile(path..file_name.."."..file_type) then
        vim.api.nvim_command("edit " ..path..file_name.."."..file_type)
        return
    end
    if file_type then
        file = io.open(path..file_name.."."..file_type, "a+")
        str = file_name .. "." ..file_type
    end
    if not file then
        vim.notify("create file error!", "error", {
            title = "error"
        })
        return
    end
    if file_type == "h" or file_type == "hpp" then
        file:write("#pragma once\n")
        file:write("#ifndef _"..string.upper(file_name).."_"..string.upper(file_type).."_\n")
        file:write("#define _"..string.upper(file_name).."_"..string.upper(file_type).."_\n")
        file:write("\n")
        file:write("\n")
        file:write("#endif")
    elseif file_type == "c" then
        if utils.hasfile(path..file_name..".h") then
            file:write([[#include "]]..file_name..".h"..[["]].."\n")
        end
    elseif file_type == "cpp" then
        if utils.hasfile(path..file_name..".hpp") then
            file:write([[#include "]]..file_name..".hpp"..[["]].."\n")
        elseif utils.hasfile(path..file_name..".h") then
            file:write([[#include "]]..file_name..".h"..[["]].."\n")
        end
    end
    io.close(file)
    vim.notify(path..str, "info", {
        title = "Create file!",
    })
    vim.api.nvim_command("edit " ..path..file_name.."."..file_type)
end


local function create_file()
    local current_dir = vim.fn.expand('%:p:h')
    current_dir = string.gsub(current_dir, [[\]], "/")
    current_dir = current_dir .. "/"
    
    -- Move all the logic into the callback function
    vim.ui.input({
        prompt = "Create file ", 
        default = current_dir, 
        completion = "dir",
    }, function (str)
        -- All the processing logic should be inside this callback
        local input
        if str then
            input = str:gsub("\\", "/")
        end
        
        utils.clear_cmd()
        
        -- Check if user cancelled the operation
        if not input then
            vim.notify("File creation cancelled", "warn", {
                title = "Cancelled"
            })
            return
        end
        
        -- Validate input path
        if input == "" then
            vim.notify("Empty path provided", "error", {
                title = "Invalid Input"
            })
            return
        end
        
        local file_name = string.match(input, ".+/([^/]+)$")
        if input == current_dir then
            vim.notify("No file name specified", "warn", {
                title = "Invalid Path"
            })
            return
        end

        -- Handle directory creation case
        if not file_name and not utils.isdir(input) then
            local success, err = pcall(function()
                utils.makedirs(input)
            end)
            if success then
                vim.notify("Created directory: " .. input, "info", {
                    title = "Directory Created"
                })
            else
                vim.notify("Failed to create directory: " .. tostring(err), "error", {
                    title = "Directory Error"
                })
            end
            return
        end

        -- Extract file extension and name
        local file_type = file_name:match("%.([^%.]+)$")
        if not file_type then
            vim.notify("File extension required", "error", {
                title = "Invalid File Name"
            })
            return
        end
        
        file_name = file_name:match("(.+)%..+") or file_name
        local path = input:match("(.*/)")
        
        if not path then
            vim.notify("Invalid path format", "error", {
                title = "Path Error"
            })
            return
        end

        -- Ensure path ends with slash
        if path:sub(-1) ~= "/" then
            path = path .. "/"
        end

        -- Create directories if needed
        if not utils.isdir(path) then
            local success, err = pcall(function()
                utils.makedirs(path)
            end)
            if not success then
                vim.notify("Failed to create directory structure: " .. tostring(err), "error", {
                    title = "Directory Error"
                })
                return
            end
        end
        
        -- Validate that we can write to this location
        local test_file_path = path .. ".nvim_cpptools_test"
        local test_file = io.open(test_file_path, "w")
        if not test_file then
            vim.notify("No write permission in directory: " .. path, "error", {
                title = "Permission Error"
            })
            return
        else
            test_file:close()
            os.remove(test_file_path)  -- Clean up test file
        end

        if file_name then
            _cf(file_name, file_type, path)
        else
            vim.notify("Could not extract file name from path", "error", {
                title = "Parse Error"
            })
        end
    end)
end

-- ==========================================================================================


-- ====================================create func def======================================= 

local function traverse_node(node, bufnr, n_info, c_info)
    local node_type = node:type()

    if node_type == "namespace_definition" then
        local name_node
        local name_field = node:field("name")
        if name_field and name_field[1] then
            name_node = name_field[1]
        else
            for child in node:iter_children() do
                local child_type = child:type()
                if child_type == "identifier" or child_type == "namespace_identifier" or child_type == "qualified_identifier" then
                    name_node = child
                    break
                end
            end
        end

        local namespace_name = name_node and ts_get_node_text(name_node, bufnr)
        if namespace_name and namespace_name ~= "" then
            namespace_name = namespace_name:gsub("^%s+", ""):gsub("%s+$", "")
            local b_r, _, e_r, _ = node:range()
            table.insert(n_info, {namespace_name, b_r + 1, e_r + 1})
        end
    elseif node_type == "class_specifier" or node_type == "struct_specifier" then
        local name_node
        local name_field = node:field("name")
        if name_field and name_field[1] then
            name_node = name_field[1]
        else
            for child in node:iter_children() do
                local child_type = child:type()
                if child_type == "type_identifier" or child_type == "identifier" then
                    name_node = child
                    break
                end
            end
        end

        local class_name = name_node and ts_get_node_text(name_node, bufnr)
        if class_name and class_name ~= "" then
            class_name = class_name:gsub("^%s+", ""):gsub("%s+$", "")
            local b_r, _, e_r, _ = node:range()
            table.insert(c_info, {class_name, b_r + 1, e_r + 1})
        end
    end

    for child_node in node:iter_children() do
        traverse_node(child_node, bufnr, n_info, c_info)
    end
end

local function get_cpp_header_info(bufnr, lang)
    local parser = get_ts_parser(bufnr, lang)
    if not parser then
        vim.notify("Treesitter parser for "..tostring(lang).." is not available", "error", {
            title = "nvim-cpptools",
        })
        return {}, {}
    end
    local tree = parser:parse()[1]
    if not tree then
        vim.notify("Treesitter parser returned no syntax tree", "warn", {
            title = "nvim-cpptools",
        })
        return {}, {}
    end
    local root = tree:root()
    local namespace_info = {}
    local class_info = {}
    traverse_node(root, bufnr, namespace_info, class_info)
    
    return namespace_info, class_info
end

local function get_select_lines(buf)
    -- local lines_begin, lines_end = vim.fn.getpos("'<")[2], vim.fn.getpos("'>")[2]
    local lines_begin, lines_end = vim.fn.getcurpos()[2], vim.fn.line("v")

    local lines_num
    if(lines_begin > lines_end) then
        local tem = lines_end
        lines_end = lines_begin
        lines_begin = tem
    end
    lines_num = lines_end - lines_begin + 1
    local lines_str = vim.api.nvim_buf_get_lines(buf, lines_begin - 1, lines_end, null) 

    return {lines_begin, lines_end, lines_num, lines_str}
end

local function create_func_def()
    local current_dir = vim.fn.expand('%:p:h')
    current_dir = string.gsub(current_dir, [[\]], "/")
    current_dir = current_dir .. "/"

    local file_name = vim.fn.bufname('%')
    local extend_name
    file_name = file_name:gsub([[\]], '/')
    file_name = file_name:gsub('^%./', '')
    extend_name = file_name
    file_name = file_name:match("(.+)%..+") or file_name
    extend_name = extend_name:match("(%.%w+)")
    local file_type = vim.bo.filetype
    file_name = file_name:gsub(".*/", "")


    if file_type == 'cpp' and (extend_name == '.hpp' or extend_name == '.h') then
        local n_info, c_info = get_cpp_header_info(0, file_type) 
        local select_lines = get_select_lines(0)
        local funcs = {}


        for _, str in ipairs(select_lines[4]) do
            local namespace = ""
            local class = ""
            local func = ""
            local pattern1 = "^%s*[%w_:]+%s+[%w_:]+%s*%([^()]*%)[^{};]*%s*;$"
            local pattern2 = "%s*[%w_:~]*%s*%([^()]*%)[^{};]*%s*;$"

            if str:find("virtual") then
                str = str:gsub("virtual", "")
            elseif str:find("static") then
                str = str:gsub("static", "")
            end
            local lastSemicolonPos = string.find(str, ";[^;]*$")
            if lastSemicolonPos then
                local substr = string.sub(str, 1, lastSemicolonPos - 1)
                substr = string.gsub(substr, "%s*final%s*$", "")
                substr = string.gsub(substr, "%s*override%s*$", "")
                str = substr .. ";"
            end



            if str:match(pattern1) then
                local ret_type, rest = str:match("(%S+)%s+((%S+)%s*%(%s*(.*)%s*%)%s*%w*);")
                local line = _ + select_lines[1] - 1
                for index, value in ipairs(c_info) do
                    if line > value[2] and line < value[3] then
                        local tem = value[1]
                        class = tem .. "::" .. class
                    end
                end
                for index, value in ipairs(n_info) do
                    if line > value[2] and line < value[3] then
                        local tem = value[1]
                        tem = tem:gsub("^%s*", "")
                        if namespace == "" then
                            namespace = tem .. "::"
                        else
                            namespace = namespace .. tem .."::"
                        end
                        namespace = namespace:gsub("^%s*", "")
                    end
                end
                local n_c = namespace..class:gsub("^%s*", "")
                func = ret_type .. " " .. n_c .. rest .. "{\n\n\n}\n"
                table.insert(funcs, func)

            elseif str:match(pattern2) then
                local line = _ + select_lines[1] - 1
                for index, value in ipairs(c_info) do
                    if line > value[2] and line < value[3] then
                        local tem = value[1]
                        class = tem .. "::" .. class
                    end
                end
                func = class..str:match("^%s*(.-)%s*;?$").."{\n\n\n}\n"
                for index, value in ipairs(n_info) do
                    if line > value[2] and line < value[3] then
                        local tem = value[1]
                        tem = tem:gsub("^%s*", "")
                        if namespace == "" then
                            namespace = tem .. "::"
                        else
                            namespace = namespace .. tem .. "::"
                        end
                        namespace = namespace:gsub("^%s*", "")
                    end
                end
                func = namespace..func:match("^%s*(.-)$")
                table.insert(funcs, func)
            end
        end


        if utils.hasfile(current_dir..file_name..".cpp") then
            local file = io.open(current_dir..file_name..".cpp", "a+")
            if not file then
                vim.notify([[can't create func imp!]], "error", {
                    title = "error"
                })
                return
            end
            for _, v in ipairs(funcs) do
                file:write(v)
            end
            io.close(file)
            vim.notify("in "..current_dir..file_name..".cpp", "info", {
                title = "Create func imp!",
            })
            vim.api.nvim_command("edit " ..current_dir..file_name..".cpp")

        elseif utils.hasfile(current_dir..file_name..".c") then
            local file = io.open(current_dir..file_name..".c", "a+")
            if not file then
                vim.notify([[can't create func imp!]], "error", {
                    title = "error"
                })
                return
            end
            for _, v in ipairs(funcs) do
                file:write(v)
            end
            io.close(file)
            vim.notify("in "..current_dir..file_name..".c", "info", {
                title = "Create func imp!",
            })
            vim.api.nvim_command("edit " ..current_dir..file_name..".c")

        else
            local file = assert(io.open(current_dir..file_name..".cpp", "w+"), "Open file error!")
            if not file then
                vim.notify([[can't create func imp!]], "error", {
                    title = "error"
                })
                return
            end
            file:write([[#include "]]..file_name..extend_name..[["]].."\n\n\n\n")
            for _, v in ipairs(funcs) do
                file:write(v)
            end
            io.close(file)
            vim.notify("in "..current_dir..file_name..".cpp", "info", {
                title = "Create imp!",
            })
            vim.api.nvim_command("edit " ..current_dir..file_name..".cpp")
        end
    else
        utils.clear_cmd()
    end
end

-- ============================================================================================


-- ==============================move lines====================================================

local mode
local buf 



local up_lines = function()
    mode = vim.fn.mode()
    buf = vim.api.nvim_get_current_buf()
    local lines_info = get_select_lines(buf)

    local ifmove = lines_info[1] - 1
    if ifmove <= 0 then
        vim.notify("can't move!", "error",{
            title = "Error"
        })
        return
    end
    for i, line in ipairs(lines_info[4]) do
        local insert_pos = lines_info[1] - 2 + i - 1
        vim.api.nvim_buf_set_lines(buf, insert_pos, insert_pos, false, {line})
        vim.api.nvim_buf_set_lines(buf, lines_info[1] + i - 1, lines_info[1] + i, false, {})
    end

    vim.api.nvim_win_set_cursor(0, {lines_info[1] - 1, 1})
    vim.api.nvim_input("<ESC>")
    vim.api.nvim_input('V')
    for i = 1, lines_info[3] - 1, 1 do
        vim.api.nvim_input('j')
    end
    -- vim.api.nvim_win_set_cursor(0, {lines_info[2] - 1, 1})
end

local down_lines = function()
    mode = vim.fn.mode()
    buf = vim.api.nvim_get_current_buf()
    local lines_info = get_select_lines(buf)

    local ifmove = lines_info[2] + 1

    if ifmove > vim.fn.line('$') then
        return
    end

    for i = lines_info[2], lines_info[1], -1 do
        local line = vim.api.nvim_buf_get_lines(buf, i - 1, i, null)[1]
        vim.api.nvim_buf_set_lines(buf, i + 1, i + 1, false, {line})
        vim.api.nvim_buf_set_lines(buf, i - 1, i, false, {})
    end
    vim.api.nvim_win_set_cursor(0, {lines_info[1] + 1, 1})
    vim.api.nvim_input("<ESC>")
    vim.api.nvim_input('V')
    for i = 1, lines_info[3] - 1, 1 do
        vim.api.nvim_input('j')
    end
    -- vim.api.nvim_win_set_cursor(0, {lines_info[2] + 1, 1})
end

local function move_lines(direction)
    if direction == "up" then
        up_lines()
    elseif direction == "down" then
        down_lines()
    end
end

-- =====================================================================================


return{
    create_file = create_file,
    create_func_def = create_func_def,
    move_lines = move_lines,
}
