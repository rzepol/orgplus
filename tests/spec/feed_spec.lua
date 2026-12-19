-- Feeds: reading RSS and Atom, the entry an item becomes, which items are
-- new, and the result compared with Emacs's org-feed.
local H = require('helpers')
local Feed = require('orgmode.org.feed')
local config = require('orgmode.config')

local fixtures = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h') .. '/fixtures/feed/'
local rss = table.concat(vim.fn.readfile(fixtures .. 'rss.xml'), '\n')
local atom = table.concat(vim.fn.readfile(fixtures .. 'atom.xml'), '\n')

local function with_feeds(feeds, run)
  local before, notify = config.org_feed_alist, vim.notify
  config.org_feed_alist = feeds
  local said = {}
  vim.notify = function(message)
    table.insert(said, message)
  end
  local ok, err = pcall(run, said)
  config.org_feed_alist, vim.notify = before, notify
  if not ok then
    error(err, 0)
  end
end

describe('feeds: reading', function()
  it('the items of an RSS feed', function()
    local items = Feed.parse(rss)
    H.eq(3, #items)
    H.eq('First & foremost', items[1].title)
    H.eq('https://example.org/first', items[1].link)
    H.eq('item-1', items[1].guid)
    H.eq(false, items[1].permalink)
    H.eq('A short description.', items[1].description)
    H.eq('Tue, 06 May 2031 15:30:00 +0000', items[1].pubDate)
  end)

  it('CDATA and entities', function()
    local items = Feed.parse(rss)
    H.eq('Second <b>item</b>', items[2].title)
    -- what is inside CDATA is taken as written
    H.eq('Line one.\nLine two &amp; more.', items[2].description)
    H.eq(true, items[2].permalink)
    H.eq('ann@example.org', items[2].author)
    H.eq('Third <description>.', items[3].description)
    H.eq('a & b < c > d " e \' f é €', Feed.unescape('a &amp; b &lt; c &gt; d &quot; e &apos; f &#233; &#x20AC;'))
  end)

  it('an item without a guid is known by its link', function()
    H.eq('https://example.org/third', Feed.parse(rss)[3].guid)
  end)

  it('the entries of an Atom feed', function()
    local items = Feed.parse(atom)
    H.eq(2, #items)
    H.eq('Atom one', items[1].title)
    H.eq('https://example.org/atom/1', items[1].link)
    H.eq('urn:example:1', items[1].guid)
    H.eq('Summary of one.', items[1].description)
    H.eq('2031-05-06T10:00:00Z', items[1].pubDate)
    H.eq('Atom "two"', items[2].title)
    H.eq('https://example.org/atom/2', items[2].link)
    H.eq('<p>Content of two.</p>', items[2].description)
  end)

  it('nothing in what is not a feed', function()
    H.eq(0, #Feed.parse('<html><body>no</body></html>'))
    H.eq(0, #Feed.parse(''))
  end)

  it('dates, in the time of this machine', function()
    -- the tests run in America/Chicago: five hours behind UTC in May
    H.eq('2031-05-06 10:30', os.date('%Y-%m-%d %H:%M', Feed.time('Tue, 06 May 2031 15:30:00 +0000')))
    H.eq('2031-05-07 01:05', os.date('%Y-%m-%d %H:%M', Feed.time('Wed, 07 May 2031 08:05:00 +0200')))
    H.eq('2031-05-06 05:00', os.date('%Y-%m-%d %H:%M', Feed.time('2031-05-06T10:00:00Z')))
    H.eq('2031-05-07 23:30', os.date('%Y-%m-%d %H:%M', Feed.time('2031-05-07T23:30:00-05:00')))
    H.eq('2031-01-15 06:00', os.date('%Y-%m-%d %H:%M', Feed.time('15 Jan 2031 12:00 GMT')))
    H.eq('2031-05-06', os.date('%Y-%m-%d', Feed.time('2031-05-06')))
    H.eq(nil, Feed.time('not a date'))
    H.eq(nil, Feed.time(nil))
  end)
end)

describe('feeds: the entry of an item', function()
  local items = Feed.parse(rss)

  it('by the default template', function()
    H.eq({
      '',
      '* First & foremost',
      '  [2031-05-06 Tue 10:30]',
      '  A short description.',
      '  [[https://example.org/first]]',
      '',
    }, Feed.format(items[1]))
  end)

  it('every line of a long field is indented; a permalink is the link', function()
    H.eq({
      '',
      '* Second <b>item</b>',
      '  [2031-05-07 Wed 01:05]',
      '  Line one.',
      '  Line two &amp; more.',
      '  [[https://example.org/second-permalink]]',
      '',
    }, Feed.format(items[2]))
  end)

  it('by a template of your own, with other fields', function()
    H.eq({ '* TODO First & foremost <2031-05-06 Tue>', 'by  at <2031-05-06 Tue 10:30> [2031-05-06 Tue]', 'https://example.org/first' }, Feed.format(items[1], '* TODO %h %t\nby %author at %T %u\n%link'))
    H.eq({ '* Second <b>item</b> ann@example.org' }, Feed.format(items[2], '* %h %author'))
  end)

  it('without a title the first line of the description is the heading', function()
    H.eq('* Only this', Feed.format({ description = 'Only this\nand more', guid = 'x' }, '* %h')[1])
    H.eq('* ???', Feed.format({ guid = 'x' }, '* %h')[1])
  end)
end)

describe('feeds: adding the new items', function()
  local items = Feed.parse(rss)
  local feed = { headline = 'News' }

  it('below the heading, after what is there, the last of the feed first', function()
    local lines = { '* Other', '* News', 'own text', '** Old entry', '* After' }
    H.eq(3, Feed.merge(lines, feed, items))
    local text = table.concat(lines, '\n')
    local third, second, first = text:find('** Third without a date', 1, true), text:find('** Second <b>item</b>', 1, true), text:find('** First & foremost', 1, true)
    H.ok(third and second and first, text)
    H.ok(text:find('** Old entry', 1, true) < third and third < second and second < first and first < text:find('* After', 1, true))
    H.ok(text:find('own text\n  :FEEDSTATUS:\n', 1, true), text)
    H.ok(text:find('  :END:\n** Old entry', 1, true), text)
    H.eq('* After', lines[#lines])
  end)

  it('a second time nothing is added, also after an entry was deleted', function()
    local lines = { '* News' }
    H.eq(3, Feed.merge(lines, feed, items))
    local once = table.concat(lines, '\n')
    H.eq(0, Feed.merge(lines, feed, items))
    H.eq(once, table.concat(lines, '\n'))
    -- delete the entries: the status still knows them
    local kept = {}
    for _, line in ipairs(lines) do
      if line:match('^%* ') or line:match('FEEDSTATUS') or line:match('^%s+%(') or line:match('^%s+:END:') then
        table.insert(kept, line)
      end
    end
    H.eq(0, Feed.merge(kept, feed, items))
    H.ok(not table.concat(kept, '\n'):find('First & foremost', 1, true))
  end)

  it('only what is new in a later fetch', function()
    local lines = { '* News' }
    Feed.merge(lines, feed, { items[1] })
    H.eq(2, Feed.merge(lines, feed, items))
    local _, count = table.concat(lines, '\n'):gsub('%*%* First & foremost', '')
    H.eq(1, count)
  end)

  it('the heading is made when it is missing', function()
    local lines = { '* Other', 'text' }
    H.eq(3, Feed.merge(lines, feed, items))
    H.eq('* News', lines[4])
    H.eq('', lines[3])
    local empty = {}
    Feed.merge(empty, feed, { items[1] })
    H.eq('* News', empty[1])
  end)

  it('entries go one level below a deeper heading', function()
    local lines = { '* Top', '** News', '* After' }
    Feed.merge(lines, feed, { items[1] })
    H.ok(table.concat(lines, '\n'):find('\n*** First & foremost\n', 1, true))
  end)

  it('a filter leaves items out, for good', function()
    local lines = { '* News' }
    local filtered = { headline = 'News', filter = function(item)
      return not item.title:find('Second', 1, true)
    end }
    H.eq(2, Feed.merge(lines, filtered, items))
    H.ok(not table.concat(lines, '\n'):find('Second', 1, true))
    H.eq(0, Feed.merge(lines, feed, items))
  end)

  it('a guid with quotes and backslashes is kept', function()
    local lines = { '* News' }
    local odd = { { guid = 'a "quoted" \\ guid', title = 'Odd', full = 'x' } }
    H.eq(1, Feed.merge(lines, feed, odd))
    H.eq(0, Feed.merge(lines, feed, odd))
  end)

  it('reads the status Emacs wrote', function()
    local lines = {
      '* News',
      '  :FEEDSTATUS:',
      '(("item-1" t "4418de5bac599b50425ad29bf2a317119cb60da2")',
      ' ("https://example.org/second-permalink" t',
      '  "3902c1521f42b4aecbe5d6e89630e24574319636"))',
      '  :END:',
    }
    H.eq(1, Feed.merge(lines, feed, items))
    H.ok(table.concat(lines, '\n'):find('Third without a date', 1, true))
  end)
end)

describe('feeds: fetching', function()
  it('a feed into a file', function()
    local path = H.tmp_org('* News\n')
    with_feeds({ news = { url = 'file://' .. fixtures .. 'rss.xml', file = path, headline = 'News' } }, function()
      H.eq(3, (Feed.update('news')))
      H.ok(H.read(path):find('** First & foremost', 1, true))
      H.eq(0, (Feed.update('news')))
    end)
  end)

  it('into a file that is open, and Atom', function()
    local path = H.tmp_org('* Inbox\n')
    vim.cmd('silent! %bwipeout!')
    vim.cmd('edit ' .. vim.fn.fnameescape(path))
    with_feeds({ atom = { url = 'file://' .. fixtures .. 'atom.xml', file = path, headline = 'Inbox' } }, function()
      H.eq(2, (Feed.update('atom')))
      local text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n')
      H.ok(text:find('** Atom one\n  [2031-05-06 Tue 05:00]\n  Summary of one.\n  [[https://example.org/atom/1]]', 1, true), text)
      H.eq(false, vim.bo.modified)
      H.ok(H.read(path):find('** Atom "two"', 1, true))
    end)
  end)

  it('all feeds, with what failed', function()
    local path = H.tmp_org('')
    with_feeds({
      news = { url = 'file://' .. fixtures .. 'rss.xml', file = path, headline = 'News' },
      atom = { url = 'file://' .. fixtures .. 'atom.xml', file = path, headline = 'Atom' },
      gone = { url = 'file:///nonexistent/feed.xml', file = path, headline = 'Gone' },
      half = { url = 'file://' .. fixtures .. 'rss.xml' },
    }, function(said)
      local total, errors = Feed.update_all()
      H.eq(5, total)
      H.eq(2, #errors)
      H.ok(said[#said]:find('5 new items from 4 feeds', 1, true), said[#said])
      H.ok(said[#said]:find('gone: cannot read', 1, true), said[#said])
      H.ok(said[#said]:find('half: url, file and headline are needed', 1, true))
      local added, err = Feed.update('nosuch')
      H.eq(nil, added)
      H.ok(err:find('no feed named', 1, true))
    end)
    with_feeds({}, function(said)
      Feed.update_all()
      H.ok(said[#said]:find('no feeds', 1, true))
    end)
  end)

  it('a fetch over the network goes through one function', function()
    local path = H.tmp_org('* News\n')
    local fetch = Feed._fetch
    local asked
    Feed._fetch = function(url)
      asked = url
      return rss
    end
    with_feeds({ news = { url = 'https://example.org/feed.xml', file = path, headline = 'News' } }, function()
      H.eq(3, (Feed.update('news')))
    end)
    Feed._fetch = fetch
    H.eq('https://example.org/feed.xml', asked)
  end)

  it('goes to the heading of a feed; the keys are mapped', function()
    local path = H.tmp_org('* Other\n* News\n** Entry\n')
    vim.cmd('silent! %bwipeout!')
    with_feeds({ news = { url = 'file:///x', file = path, headline = 'News' } }, function()
      Feed.choose_inbox()
      H.eq(path, vim.api.nvim_buf_get_name(0))
      H.eq(2, vim.api.nvim_win_get_cursor(0)[1])
    end)
    local found = {}
    for _, map in ipairs(vim.api.nvim_buf_get_keymap(0, 'n')) do
      found[map.desc or ''] = true
    end
    H.ok(found['org feed update all'])
    H.ok(found['org feed goto inbox'])
    H.eq(2, vim.fn.exists(':OrgplusFeedUpdate'))
  end)
end)

describe('feeds: compared with Emacs', function()
  it('the entries are the same', function()
    -- dates in the zone of the tests, since Emacs does not convert them
    local xml = [[<?xml version="1.0"?>
<rss version="2.0"><channel><title>T</title>
<item><title>One &amp; only</title><link>https://example.org/1</link><guid isPermaLink="false">g1</guid>
<pubDate>Tue, 06 May 2031 15:30:00 -0500</pubDate><description>Description one.</description></item>
<item><title>Two</title><link>https://example.org/2</link><guid>https://example.org/perma2</guid>
<pubDate>Wed, 07 May 2031 08:05:00 -0500</pubDate><description>Description two.</description></item>
</channel></rss>]]
    local source = vim.fn.tempname() .. '.xml'
    vim.fn.writefile(vim.split(xml, '\n', { plain = true }), source)
    local base = '* Other\n* News\nown text\n** Old entry\n* After\n'
    local theirs, ours = H.tmp_org(base), H.tmp_org(base)
    H.emacs({ '--eval', ([[(progn (require 'org-feed)
      (setq org-feed-alist '(("news" "file://%s" "%s" "News")))
      (org-feed-update "news")
      (with-current-buffer (find-file-noselect "%s") (save-buffer)))]]):format(source, theirs, theirs) })
    with_feeds({ news = { url = 'file://' .. source, file = ours, headline = 'News' } }, function()
      H.eq(2, (Feed.update('news')))
    end)
    local function without_status(text)
      return (text:gsub(':FEEDSTATUS:.-:END:', ':FEEDSTATUS: :END:'))
    end
    H.eq(without_status(H.read(theirs)), without_status(H.read(ours)))
    os.remove(source)
  end)
end)
