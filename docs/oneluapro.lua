-- Pandoc filter for sqlean.html. It makes one page of docs/oneluapro.md.in and
-- the chapters docs/*.md of sqlean, so that upstream's files stay unchanged:
-- - removes what does not apply to OneLuaPro, where the extensions are built
--   in: the sections "Installation and usage" and the .load commands
-- - gives every heading an id of its own (many chapters have a section
--   "Reference") and adapts the links, also those from one file to another
-- A link to a missing heading or chapter is an error and stops the build.

local stringify = pandoc.utils.stringify

local DROPPED_SECTION = "Installation and usage"

-- Headings that are not worth a line in the table of contents
local UNLISTED = { ["Reference"] = true, ["Acknowledgements"] = true }

-- Id of a heading as GitHub makes it, upstream's links rely on it
local function slug (text)
   return (text:lower():gsub("[^%w_%- \128-\255]", ""):gsub(" ", "-"))
end

-- "text: String functions in SQLite" -> "text"
local function chapterName (header)
   local title = stringify(header)
   return title:match("^([%w_]+):") or slug(title)
end

-- Removes the section DROPPED_SECTION of every chapter
local function dropSections (blocks)
   local kept = pandoc.List()
   local level
   for _, block in ipairs(blocks) do
      if block.t == "Header" then
         if level and block.level <= level then
            level = nil
         end
         if not level and stringify(block) == DROPPED_SECTION then
            level = block.level
         end
      end
      if not level then
         kept:insert(block)
      end
   end
   return kept
end

-- Splits the page at the headings of level 1
local function splitChapters (blocks)
   local chapters = pandoc.List()
   for _, block in ipairs(blocks) do
      if block.t == "Header" and block.level == 1 then
         chapters:insert({ name = chapterName(block), ids = {},
                           blocks = pandoc.List() })
      end
      assert(#chapters > 0, "text before the first chapter")
      chapters[#chapters].blocks:insert(block)
   end
   return chapters
end

-- Sets the ids: "text" (chapter), "text-reference" (section), "text_like"
-- (function). chapter.ids maps upstream's id to the new one.
local function setIds (chapter, used)
   for _, block in ipairs(chapter.blocks) do
      if block.t == "Header" then
         local old = slug(stringify(block))
         local new = old
         if block.level == 1 then
            new = chapter.name
         elseif block.level == 2 then
            new = chapter.name .. "-" .. old
         end
         if used[new] then
            error("sqlean docs: two headings with the id " .. new)
         end
         used[new] = true
         chapter.ids[old] = new
         block.identifier = new
         if UNLISTED[stringify(block)] then
            block.classes = { "unnumbered", "unlisted" }
         end
      end
   end
end

-- Removes the links to dropped sections, with the separator in front of them
local function dropLinks (inlines)
   local kept = pandoc.List()
   for _, inline in ipairs(inlines) do
      if inline.t == "Link" and inline.target == "#" .. slug(DROPPED_SECTION)
      then
         while #kept > 0 and (kept[#kept].t == "Space"
                              or kept[#kept].t == "SoftBreak"
                              or kept[#kept].text == "•") do
            kept:remove()
         end
      else
         kept:insert(inline)
      end
   end
   return kept
end

local function adaptLink (link, chapter, names)
   local id = link.target:match("^#(.+)$")
   local file = link.target:match("^([%w_]+)%.md$")
   if id then
      link.target = "#" .. (chapter.ids[id] or error(
         "sqlean docs: no heading for the link #" .. id .. " in chapter "
         .. chapter.name))
   elseif file then
      if not names[file] then
         error("sqlean docs: no chapter for the link " .. link.target)
      end
      link.target = "#" .. file
   elseif not link.target:match("^https?://")
      and not link.target:match("^%.%./") then
      -- no link, but a regular expression in vsv.md: [eE](+|-)
      return pandoc.Str("[" .. stringify(link) .. "](" .. link.target .. ")")
   end
   return link
end

-- Removes .load commands and the empty lines after them
local function dropLoad (code)
   local text = ("\n" .. code.text):gsub("\nsqlite> %.load [^\n]*", "")
   text = text:gsub("\n%.load [^\n]*\n*", "\n")
   code.text = text:gsub("^\n", "")
   return code
end

function Pandoc (doc)
   local chapters = splitChapters(dropSections(doc.blocks))
   local used, names = {}, {}
   for _, chapter in ipairs(chapters) do
      setIds(chapter, used)
      names[chapter.name] = true
   end
   local blocks = pandoc.List()
   for _, chapter in ipairs(chapters) do
      blocks:extend(chapter.blocks:map(function (block)
         return block:walk({ Inlines = dropLinks }):walk({
            Link = function (link)
               return adaptLink(link, chapter, names)
            end
         })
      end))
   end
   doc.blocks = pandoc.Blocks(blocks):walk({ CodeBlock = dropLoad })
   return doc
end
