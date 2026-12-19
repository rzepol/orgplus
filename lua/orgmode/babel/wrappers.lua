-- SPDX-License-Identifier: GPL-3.0-or-later
-- GNU Emacs result wrappers embedded in Lua by orgplus on 2026-12-14.
-- ob-python.el, ob-perl.el, ob-ruby.el: Copyright (C) 2009-2026 Free Software Foundation, Inc.
-- ob-js.el: Copyright (C) 2010-2026 Free Software Foundation, Inc.
-- ob-lua.el: Copyright (C) 2014, 2016-2026 Free Software Foundation, Inc.
-- See LICENSE and THIRD_PARTY_NOTICES.md in the project root.

-- Wrappers that make a script write the value of its last expression to a
-- file. Copied from Emacs (ob-python.el, ob-lua.el, ob-perl.el, ob-ruby.el,
-- ob-js.el) so that values come out as they do there. `%s` are filled by
-- babel/lang.lua.
return {
  python_def = [==[
def __org_babel_python_format_value(result, result_file, result_params):
    with open(result_file, 'w') as __org_babel_python_tmpfile:
        if 'graphics' in result_params:
            result.savefig(result_file)
        elif 'pp' in result_params:
            import pprint
            __org_babel_python_tmpfile.write(pprint.pformat(result))
        elif 'list' in result_params and isinstance(result, dict):
            __org_babel_python_tmpfile.write(str(['{} :: {}'.format(k, v) for k, v in result.items()]))
        else:
            if not set(result_params).intersection(['scalar', 'verbatim', 'raw']):
                def dict2table(res):
                    if isinstance(res, dict):
                        return [(k, dict2table(v)) for k, v in res.items()]
                    elif isinstance(res, list) or isinstance(res, tuple):
                        return [dict2table(x) for x in res]
                    else:
                        return res
                if 'table' in result_params:
                    result = dict2table(result)
                try:
                    import pandas
                except ImportError:
                    pass
                else:
                    if isinstance(result, pandas.DataFrame) and 'table' in result_params:
                        result = [[result.index.name or ''] + list(result.columns)] + [None] + [[i] + list(row) for i, row in result.iterrows()]
                    elif isinstance(result, pandas.Series) and 'table' in result_params:
                        result = list(result.items())
                try:
                    import numpy
                except ImportError:
                    pass
                else:
                    if isinstance(result, numpy.ndarray):
                        if 'table' in result_params:
                            result = result.tolist()
                        else:
                            result = repr(result)
            __org_babel_python_tmpfile.write(str(result))]==],
  lua = [==[

function main()
%s
end

function dump(it, indent)
   if indent == nil then
      indent = ''
   end

   if type(it) == 'table' and %s then
      local result = ''

      if #indent ~= 0 then
         result = result .. '\n'
      end

      local keys = {}
      for key in pairs(it) do
        table.insert(keys, key)
      end

      table.sort(keys)

      for index, key in pairs(keys) do
         local value = it[key]
         result = result
            .. indent
            .. dump(key)
            .. ' = '
            .. dump(value, indent .. '  ')
         if index ~= #keys then
            result = result .. '\n'
         end
      end

      return result
   else
      return string.gsub(tostring(it), '"', '\"')
   end
end

function combine(...)
  local result = {}

  for index = 1, select('#', ...) do
    result[index] = dump(select(index, ...))
  end

  if #result == 1 then
    local value = result[1]
    if string.find(value, '[%%(%%[{]') == 1 then
      return '"' .. value .. '"'
    else
      return value
    end
  end

  return '"' .. table.concat(result, '%s') .. '"'
end

output = io.open('%s', 'w')
output:write(combine(main()))
output:close()]==],
  perl = [==[
{
    my $babel_sub = sub {
        %s
    };
    open my $BOH, qq(>%s) or die qq(Perl: Could not open output file.$/);
    my $rv = &$babel_sub();
    my $rt = ref $rv;
    select $BOH;
    if (qq(ARRAY) eq $rt) {
        local $\=$/;
        local $,=qq(	);
	foreach my $rv ( @$rv ) {
	    my $rt = ref $rv;
	    if (qq(ARRAY) eq $rt) {
		print @$rv;
	    } else {
		print $rv;
	    }
	}
    } else {
	print $rv;
    }
}]==],
  ruby = [==[

results = (lambda do
%s
end).call
File.open('%s', 'w'){ |f| f.write((results.class == String) ? results : results.inspect) }
]==],
  ruby_pp = [==[

require 'pp'
results = (lambda do
%s
end).call
File.open('%s', 'w') do |f|
  $stdout = f
  pp results
end
]==],
  js = [==[
require('process').stdout.write(require('util').inspect(function(){%s
}()));]==],
}
