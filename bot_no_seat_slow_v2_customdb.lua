-- bot_no_seat_slow_v2.lua
-- 끝말잇기 hint bot — clean rewrite. OBSERVE-ONLY: never types, submits, or fires
-- any remote. It only READS GameData and shows a word for the human to type.
--
-- The ENGINE (between the markers below) is the racebot strategy + kt shell,
-- injected by build_bots.py from racebot.lua + kt_engine.lua (2026-07-06). The
-- strategy is the residual-relabel race engine (kkutu_research, measured 433:5
-- vs the old policy).
--
-- Why the class model: this build's GameData exposes only CurrentTurnPlayer /
-- StartingLetter / Players(+Lives) — NO word field. The opponent's exact word is
-- unobservable. But every played word shows up as a StartingLetter transition
-- (my-end -> new-letter). We record that transition's (start,end) CLASS and treat
-- all same-class words as interchangeable — the offline engine runs on the SAME
-- abstraction, which is why the port is exact.
--
-- Data: a SINGLE payload racebot_data.json (racebot-v2-refined: meta/syl2node/
-- avail[multi-source]/class_to/class_count/self_loop/static_loss/pools) replaces
-- the old dict/routes/openers/racedata stack. Consumption is driven by OBSERVED
-- transitions (state.play -> RaceBot:consumePair); the strategy only picks.

--
-- ⚙️ STRATEGY ENGINE below is SHARED with bot_chair.lua and INJECTED by
-- build_bots.py from racebot.lua + kt_engine.lua. Do NOT edit between the
-- markers here — edit those and re-run build_bots.py. Only the POSTLUDE after
-- ===ENGINE_END=== (onMyTurn=display, GUI, boot) is slow-specific.
-- ===ENGINE_BEGIN===
-- ---- racebot.lua (verbatim strategy module; wrapped so its locals stay nested) ----
RaceBot = (function()
local RaceBot = {}
RaceBot.__index = RaceBot

local UNKNOWN, WIN, LOSS = 0, 1, 2
local INF = 1e9
local OPEN_TOPK = 12
local OPEN_WORDS_PER_NODE = 2

local function firstSyl(w) return string.sub(w, 1, 3) end
local function lastSyl(w) return string.sub(w, -3) end

function RaceBot.new(data, opts)
    local self = setmetatable({}, RaceBot)
    self.data = data
    self.openProven = not (opts and opts.openProven == false)
    self.learnKills = not (opts and opts.learnKills == false)
    self.killSrc = {}
    self.hostile = false
    self.basinAware = (opts and opts.basinAware == true) or false
    if data.seed_kill_sources then
        for _, p in ipairs(data.seed_kill_sources) do self.killSrc[p] = true end
    end
    self.exact = not (opts and opts.exact == false)
    self.deadKills = not (opts and opts.deadKills == false)
    self.deadNodeWords = {}
    self.deadWordSet = {}
    if data.dead_kill then
        for k, words in pairs(data.dead_kill) do
            local primary = tonumber(k)
            self.deadNodeWords[primary] = words
            for _, w in ipairs(words) do self.deadWordSet[w] = true end
        end
        local classWords = data.dead_kill_classes or data.pools or {}
        for key, words in pairs(classWords) do
            local cid = tonumber(key)
            for _, w in ipairs(words) do
                if self.deadWordSet[w] then
                    local avail = (data.avail or {})[cid] or {}
                    for _, u in ipairs(avail) do
                        if u ~= avail[1] then
                            self.deadNodeWords[u] = self.deadNodeWords[u] or {}
                            table.insert(self.deadNodeWords[u], w)
                        end
                    end
                end
            end
        end
    end
    self.exactBudget = (opts and opts.exactBudget) or 4000
    self.exactDeadline = (opts and opts.exactDeadline) or 0.7
    self.exactMaxWords = (opts and opts.exactMaxWords) or 0
    self.n = data.meta.n_nodes
    self.nc = data.meta.n_classes

    local outC, inC = {}, {}
    for u = 1, self.n do outC[u] = {}; inC[u] = {} end
    for c = 1, self.nc do
        for _, p in ipairs(data.avail[c]) do
            outC[p][#outC[p] + 1] = c
        end
        local t = data.class_to[c]
        inC[t][#inC[t] + 1] = c
    end
    self.outC, self.inC = outC, inC

    self.staticLoss = {}
    for _, v in ipairs(data.static_loss) do self.staticLoss[v] = true end

    self.openerPools = data.opener_pools or {}
    self.openerTraps = {}
    for _, v in ipairs(data.opener_traps or {}) do self.openerTraps[v] = true end

    self:reset()
    return self
end

function RaceBot:reset()
    local live, total = {}, {}
    for u = 1, self.n do total[u] = 0 end
    for c = 1, self.nc do
        local k = self.data.class_count[c]
        live[c] = k
        for _, p in ipairs(self.data.avail[c]) do total[p] = total[p] + k end
    end
    self.live, self.total = live, total
    self.used = {}
    self.dead = {}
    self.myLanding = nil
    self.roundFresh = true
    self.iOpen = false
    self.pending = nil
    self.pendingCid = nil
    self.queue, self.queueNote, self.queueCid, self.qi = {}, {}, {}, 0
    self.note = nil
    self.hostile = false
    self.counters = { relabels = 0, oppInferred = 0, phantomOpeners = 0,
                      unknownTransitions = 0, rejects = 0, negClamped = 0,
                      killAvoids = 0, killsLearned = 0, deadKillSrcs = 0 }
end

function RaceBot:roundStart(iOpen)
    self.myLanding = nil
    self.roundFresh = true
    self.iOpen = iOpen and true or false
    self.pending = nil
    self.pendingCid = nil
    self.queue, self.queueNote, self.queueCid, self.qi = {}, {}, {}, 0
end

function RaceBot:setHostile()
    self.hostile = true
end

function RaceBot:learnKill(p)
    if p and not self.killSrc[p] then
        self.killSrc[p] = true
        self.counters.killsLearned = self.counters.killsLearned + 1
    end
end

function RaceBot:isKillLanding(v)
    return self.learnKills and self.hostile and self.killSrc[v] == true
end

function RaceBot:_basinPass(label, rank)
    if not self.basinAware then return end
    local n, live = self.n, self.live
    local forced, nf = {}, 0
    for u = 1, n do
        if label[u] == UNKNOWN then
            local escT, escK, bad, multi = nil, 0, false, false
            for _, cid in ipairs(self.outC[u]) do
                if live[cid] > 0 then
                    local v = self.data.class_to[cid]
                    if label[v] == LOSS then bad = true; break
                    elseif label[v] ~= WIN then
                        if v == u then bad = true; break end
                        if escT == nil then escT = v
                        elseif escT ~= v then multi = true; break end
                        escK = escK + live[cid]
                    end
                end
            end
            if (not bad) and (not multi) and escT then
                local rk = 0
                for _, cid in ipairs(self.outC[escT]) do
                    if live[cid] > 0 and self.data.class_to[cid] == u then rk = rk + live[cid] end
                end
                if rk >= escK then nf = nf + 1; forced[nf] = u end
            end
        end
    end
    if nf == 0 then return end
    local undec = {}
    for u = 1, n do
        local c = 0
        for _, cid in ipairs(self.outC[u]) do if live[cid] > 0 then c = c + 1 end end
        undec[u] = c
        label[u] = UNKNOWN; rank[u] = -1
    end
    local q, head = {}, 1
    for u = 1, n do
        if undec[u] == 0 then label[u] = LOSS; rank[u] = 0; q[#q + 1] = u end
    end
    for i = 1, nf do
        local u = forced[i]
        if label[u] ~= LOSS then label[u] = LOSS; rank[u] = 0; q[#q + 1] = u end
    end
    while head <= #q do
        local y = q[head]; head = head + 1
        for _, cid in ipairs(self.inC[y]) do
            if live[cid] > 0 then
                for _, x in ipairs(self.data.avail[cid]) do
                    if label[x] == UNKNOWN then
                        if label[y] == LOSS then
                            label[x] = WIN; rank[x] = rank[y] + 1; q[#q + 1] = x
                        else
                            undec[x] = undec[x] - 1
                            if undec[x] == 0 then
                                label[x] = LOSS; rank[x] = rank[y] + 1; q[#q + 1] = x
                            end
                        end
                    end
                end
            end
        end
    end
    self.counters.basinsForced = (self.counters.basinsForced or 0) + nf
end

function RaceBot:_forceKillSources(label, rank)
    if not (self.learnKills and self.hostile) then return end
    for p in pairs(self.killSrc) do
        if label[p] ~= WIN then
            label[p] = WIN
            if rank[p] == nil or rank[p] < 0 then rank[p] = 0 end
            self.counters.killAvoids = self.counters.killAvoids + 1
        end
    end
end

function RaceBot:_liveDeadSources()
    local srcs, ns = {}, 0
    for u, words in pairs(self.deadNodeWords) do
        for _, w in ipairs(words) do
            if not self.used[w] and not self.dead[w] then
                ns = ns + 1; srcs[ns] = u; break
            end
        end
    end
    return srcs
end

function RaceBot:_forceDeadKills(label, rank)
    if not self.deadKills then return end
    local dead = self:_liveDeadSources()
    if #dead == 0 then return end
    local n, live = self.n, self.live
    local undec = {}
    for u = 1, n do
        local c = 0
        for _, cid in ipairs(self.outC[u]) do if live[cid] > 0 then c = c + 1 end end
        undec[u] = c
        label[u] = UNKNOWN; rank[u] = -1
    end
    local q, head = {}, 1
    for _, u in ipairs(dead) do
        if label[u] ~= WIN then label[u] = WIN; rank[u] = 1; q[#q + 1] = u end
    end
    for u = 1, n do
        if label[u] == UNKNOWN and undec[u] == 0 then
            label[u] = LOSS; rank[u] = 0; q[#q + 1] = u
        end
    end
    while head <= #q do
        local y = q[head]; head = head + 1
        for _, cid in ipairs(self.inC[y]) do
            if live[cid] > 0 then
                for _, x in ipairs(self.data.avail[cid]) do
                    if label[x] == UNKNOWN then
                        if label[y] == LOSS then
                            label[x] = WIN; rank[x] = rank[y] + 1; q[#q + 1] = x
                        else
                            undec[x] = undec[x] - 1
                            if undec[x] == 0 then
                                label[x] = LOSS; rank[x] = rank[y] + 1; q[#q + 1] = x
                            end
                        end
                    end
                end
            end
        end
    end
    self.counters.deadKillSrcs = #dead
end

function RaceBot:_consume(cid)
    if self.live[cid] > 0 then
        self.live[cid] = self.live[cid] - 1
        local f = self.data.avail[cid][1]
        self.total[f] = self.total[f] - 1
    else
        self.counters.negClamped = self.counters.negClamped + 1
    end
end

local function availHas(av, p)
    for _, x in ipairs(av) do
        if x == p then return true end
    end
    return false
end

function RaceBot:_relabel()
    local n, live = self.n, self.live
    local label, rank, undec = {}, {}, {}
    for u = 1, n do
        label[u] = UNKNOWN
        rank[u] = -1
        local c = 0
        for _, cid in ipairs(self.outC[u]) do
            if live[cid] > 0 then c = c + 1 end
        end
        undec[u] = c
    end
    local q, head = {}, 1
    for u = 1, n do
        if undec[u] == 0 then
            label[u] = LOSS; rank[u] = 0; q[#q + 1] = u
        end
    end
    while head <= #q do
        local y = q[head]; head = head + 1
        for _, cid in ipairs(self.inC[y]) do
            if live[cid] > 0 then
                for _, x in ipairs(self.data.avail[cid]) do
                    if label[x] == UNKNOWN then
                        if label[y] == LOSS then
                            label[x] = WIN; rank[x] = rank[y] + 1; q[#q + 1] = x
                        else
                            undec[x] = undec[x] - 1
                            if undec[x] == 0 then
                                label[x] = LOSS; rank[x] = rank[y] + 1
                                q[#q + 1] = x
                            end
                        end
                    end
                end
            end
        end
    end
    self.counters.relabels = self.counters.relabels + 1
    return label, rank
end

function RaceBot:_safeStats(label)
    local sw, sd = {}, {}
    for u = 1, self.n do sw[u] = 0; sd[u] = 0 end
    for c = 1, self.nc do
        local k = self.live[c]
        if k > 0 then
            local av = self.data.avail[c]
            local v = self.data.class_to[c]
            if label[v] == UNKNOWN then
                for _, u in ipairs(av) do sw[u] = sw[u] + k end
            end
            for _, u in ipairs(av) do
                if label[u] == UNKNOWN then sd[v] = sd[v] + k; break end
            end
        end
    end
    return { safeWords = sw, senders = sd }
end

function RaceBot:_raceKey(cid, label, stats, u)
    local v = self.data.class_to[cid]
    local oppSafe = stats.safeWords[v] - ((u == v) and 1 or 0)
    local floor = INF
    for _, c2 in ipairs(self.outC[v]) do
        local k = self.live[c2] - ((c2 == cid) and 1 or 0)
        if k > 0 then
            local x = self.data.class_to[c2]
            if label[x] == UNKNOWN then
                local fx = stats.safeWords[x] - ((x == u) and 1 or 0)
                if fx < floor then floor = fx end
            end
        end
    end
    local senders = stats.senders[v] - ((label[u] == UNKNOWN) and 1 or 0)
    return oppSafe, -floor, -senders
end

local RPWIN, RPLOSS, RUNPROVEN = 1, -1, 0

function RaceBot:_extractRegion(root, label)
    if label[root] ~= UNKNOWN then return nil end
    local nid, nodes = {}, {}
    nid[root] = 1; nodes[1] = root
    local q, head = { root }, 1
    while head <= #q do
        local u = q[head]; head = head + 1
        for _, cid in ipairs(self.outC[u]) do
            if self.live[cid] > 0 then
                local v = self.data.class_to[cid]
                if label[v] == UNKNOWN and not nid[v] then
                    nodes[#nodes + 1] = v; nid[v] = #nodes; q[#q + 1] = v
                end
            end
        end
    end
    local nloc = #nodes
    local seen, rclasses = {}, {}
    for i = 1, nloc do
        for _, cid in ipairs(self.outC[nodes[i]]) do
            if self.live[cid] > 0 and nid[self.data.class_to[cid]] and not seen[cid] then
                seen[cid] = true; rclasses[#rclasses + 1] = cid
            end
        end
    end
    table.sort(rclasses)
    local slotOf, counts, totalWords = {}, {}, 0
    for s, cid in ipairs(rclasses) do
        slotOf[cid] = s; counts[s] = self.live[cid]; totalWords = totalWords + self.live[cid]
    end
    local out, inn = {}, {}
    for i = 1, nloc do out[i] = {}; inn[i] = {} end
    for s, cid in ipairs(rclasses) do
        local t = nid[self.data.class_to[cid]]
        for _, p in ipairs(self.data.avail[cid]) do
            local pl = nid[p]
            if pl then
                out[pl][#out[pl] + 1] = { s, t }
                inn[t][#inn[t] + 1] = { s, pl }
            end
        end
    end
    local function bySlot(a, b)
        if a[1] ~= b[1] then return a[1] < b[1] end
        return a[2] < b[2]
    end
    for i = 1, nloc do table.sort(out[i], bySlot); table.sort(inn[i], bySlot) end
    return { nid = nid, nodes = nodes, nloc = nloc, rclasses = rclasses,
             slotOf = slotOf, counts = counts, out = out, inn = inn,
             totalWords = totalWords, changed = {}, memo = {}, visits = 0,
             maxNodes = self.exactBudget, maxDepth = 0, exhausted = false }
end

local function cbrsRelabel(R)
    local nloc, counts, out, inn = R.nloc, R.counts, R.out, R.inn
    local label, und = {}, {}
    local q, head = {}, 1
    for u = 1, nloc do
        local c = 0
        for _, e in ipairs(out[u]) do if counts[e[1]] > 0 then c = c + 1 end end
        und[u] = c
        if c == 0 then label[u] = RPLOSS; q[#q + 1] = u else label[u] = RUNPROVEN end
    end
    while head <= #q do
        local y = q[head]; head = head + 1
        local ly = label[y]
        for _, e in ipairs(inn[y]) do
            local slot, x = e[1], e[2]
            if counts[slot] > 0 and label[x] == RUNPROVEN then
                if ly == RPLOSS then
                    label[x] = RPWIN; q[#q + 1] = x
                else
                    und[x] = und[x] - 1
                    if und[x] == 0 then label[x] = RPLOSS; q[#q + 1] = x end
                end
            end
        end
    end
    return label
end

local function cbrsApply(R, slot)
    R.counts[slot] = R.counts[slot] - 1
    R.changed[slot] = (R.changed[slot] or 0) + 1
end
local function cbrsUnapply(R, slot)
    R.counts[slot] = R.counts[slot] + 1
    local c = R.changed[slot]
    if c == 1 then R.changed[slot] = nil else R.changed[slot] = c - 1 end
end

local function cbrsKey(u, changed)
    local slots = {}
    for slot in pairs(changed) do slots[#slots + 1] = slot end
    table.sort(slots)
    local parts = {}
    for i, slot in ipairs(slots) do parts[i] = slot .. ":" .. changed[slot] end
    return u .. "|" .. table.concat(parts, ";")
end

function RaceBot:_cbrsSolveFrom(R, startLocal)
    local stack = { { u = startLocal, stage = "enter" } }
    local ret = RUNPROVEN
    while #stack > 0 do
        local fr = stack[#stack]
        if fr.stage == "enter" then
            if R.deadlineAt and R.visits % 256 == 0 and os.clock() >= R.deadlineAt then
                R.exhausted = true; ret = RUNPROVEN; stack[#stack] = nil
            elseif R.visits >= R.maxNodes then
                R.exhausted = true; ret = RUNPROVEN; stack[#stack] = nil
            else
                if #stack > R.maxDepth then R.maxDepth = #stack end
                local key = cbrsKey(fr.u, R.changed)
                local hit = R.memo[key]
                if hit ~= nil then
                    ret = hit; stack[#stack] = nil
                else
                    R.visits = R.visits + 1
                    local label = cbrsRelabel(R)
                    if label[fr.u] ~= RUNPROVEN then
                        ret = label[fr.u]; R.memo[key] = ret; stack[#stack] = nil
                    else
                        local counts, out = R.counts, R.out
                        local cands = {}
                        for _, e in ipairs(out[fr.u]) do
                            if counts[e[1]] > 0 then cands[#cands + 1] = e end
                        end
                        local function livo(v)
                            local s = 0
                            for _, e in ipairs(out[v]) do s = s + counts[e[1]] end
                            return s
                        end
                        table.sort(cands, function(a, b)
                            local ka = (label[a[2]] == RUNPROVEN) and 0 or 1
                            local kb = (label[b[2]] == RUNPROVEN) and 0 or 1
                            if ka ~= kb then return ka < kb end
                            local la, lb = livo(a[2]), livo(b[2])
                            if la ~= lb then return la < lb end
                            return a[1] < b[1]
                        end)
                        fr.key = key; fr.cands = cands; fr.i = 1
                        fr.sawUnknown = false; fr.childActive = false
                        fr.stage = "loop"
                    end
                end
            end
        else
            local popped = false
            if fr.childActive then
                cbrsUnapply(R, fr.appliedSlot)
                fr.childActive = false
                if ret == RPLOSS then
                    R.memo[fr.key] = RPWIN; ret = RPWIN
                    stack[#stack] = nil; popped = true
                elseif ret == RUNPROVEN then
                    fr.sawUnknown = true
                end
                if not popped then fr.i = fr.i + 1 end
            end
            if not popped then
                if fr.i <= #fr.cands then
                    local e = fr.cands[fr.i]
                    cbrsApply(R, e[1])
                    fr.appliedSlot = e[1]; fr.childActive = true
                    stack[#stack + 1] = { u = e[2], stage = "enter" }
                elseif fr.sawUnknown then
                    ret = RUNPROVEN; stack[#stack] = nil
                else
                    R.memo[fr.key] = RPLOSS; ret = RPLOSS; stack[#stack] = nil
                end
            end
        end
    end
    return ret
end

function RaceBot:_cbrsSolveChild(R, cid, v)
    local slot = R.slotOf[cid]
    if slot == nil or R.counts[slot] <= 0 then return RUNPROVEN end
    cbrsApply(R, slot)
    local r = self:_cbrsSolveFrom(R, R.nid[v])
    cbrsUnapply(R, slot)
    return r
end

local function lex4(a, b)
    if a[1] ~= b[1] then return a[1] < b[1] end
    if a[2] ~= b[2] then return a[2] < b[2] end
    if a[3] ~= b[3] then return a[3] < b[3] end
    return a[4] < b[4]
end

function RaceBot:_pushPool(queue, notes, cids, cid, note, cap)
    local pool = self.data.pools[cid]
    if not pool then return end
    local added = 0
    for _, w in ipairs(pool) do
        if not self.used[w] and not self.dead[w] then
            queue[#queue + 1] = w
            notes[#notes + 1] = note
            cids[#cids + 1] = cid
            added = added + 1
            if cap and added >= cap then return end
        end
    end
end

function RaceBot:_buildChainQueue(u)
    local label, rank = self:_relabel()
    self:_forceDeadKills(label, rank)
    self:_basinPass(label, rank)
    self:_forceKillSources(label, rank)
    local queue, notes, cids = {}, {}, {}
    local hanb, yudo, safe, risk = {}, {}, {}, {}
    if self.deadKills then
        for _, cid in ipairs(self.outC[u]) do
            if self.live[cid] > 0 then
                for _, w in ipairs(self.data.pools[cid] or {}) do
                    if self.deadWordSet[w] and not self.used[w]
                            and not self.dead[w] then
                        queue[#queue + 1] = w
                        notes[#notes + 1] = "한방"
                        cids[#cids + 1] = cid
                    end
                end
            end
        end
    end
    for _, cid in ipairs(self.outC[u]) do
        if self.live[cid] > 0 then
            local v = self.data.class_to[cid]
            local opp = self.total[v]
                - ((self.data.avail[cid][1] == v) and 1 or 0)
            if opp <= 0 then
                hanb[#hanb + 1] = { cid, 0, 0, cid }
            elseif label[v] == LOSS then
                yudo[#yudo + 1] = { rank[v], opp, 0, cid }
            elseif label[v] == WIN then
                local killFlag = self:isKillLanding(v) and 1 or 0
                risk[#risk + 1] = { killFlag, -rank[v], opp, cid }
            else
                safe[#safe + 1] = cid
            end
        end
    end
    table.sort(hanb, lex4)
    table.sort(yudo, lex4)
    table.sort(risk, lex4)
    for _, e in ipairs(hanb) do
        self:_pushPool(queue, notes, cids, e[4], "한방")
    end
    for _, e in ipairs(yudo) do
        self:_pushPool(queue, notes, cids, e[4], "유도-res")
    end
    if #safe > 0 then
        local stats = self:_safeStats(label)
        local keyed = {}
        for _, cid in ipairs(safe) do
            local a, b, c = self:_raceKey(cid, label, stats, u)
            keyed[#keyed + 1] = { a, b, c, cid }
        end
        table.sort(keyed, lex4)
        local exactCid, losers = nil, {}
        if self.exact and label[u] == UNKNOWN then
            local R = self:_extractRegion(u, label)
            if R and self.exactMaxWords and self.exactMaxWords > 0
               and R.totalWords > self.exactMaxWords then R = nil end
            if R then
                R.deadlineAt = os.clock() + self.exactDeadline
                for _, e in ipairs(keyed) do
                    local cid = e[4]
                    local r = self:_cbrsSolveChild(R, cid, self.data.class_to[cid])
                    if r == RPLOSS then exactCid = cid; break
                    elseif r == RPWIN then losers[cid] = true end
                end
            end
        end
        if exactCid then
            self:_pushPool(queue, notes, cids, exactCid, "race-exact")
        end
        for _, e in ipairs(keyed) do
            if e[4] ~= exactCid and not losers[e[4]] then
                self:_pushPool(queue, notes, cids, e[4], "race-count")
            end
        end
        for _, e in ipairs(keyed) do
            if e[4] ~= exactCid and losers[e[4]] then
                self:_pushPool(queue, notes, cids, e[4], "race-count-disproven")
            end
        end
    end
    for _, e in ipairs(risk) do
        self:_pushPool(queue, notes, cids, e[4], "위험")
    end
    return queue, notes, cids
end

function RaceBot:_pickOpenClass(v)
    local best, bestKey
    for _, cid in ipairs(self.inC[v]) do
        if self.live[cid] > 0 then
            if not self.data.self_loop[cid] or self.total[v] >= 2 then
                local key = -self.live[cid] * (self.nc + 1) + cid
                if best == nil or key < bestKey then best, bestKey = cid, key end
            end
        end
    end
    return best
end

function RaceBot:_buildOpenQueue()
    local label, rank = self:_relabel()
    self:_basinPass(label, rank)
    self:_forceKillSources(label, rank)
    local stats = self:_safeStats(label)
    local queue, notes, cids = {}, {}, {}
    local t0, t1, t2 = {}, {}, {}
    for v = 1, self.n do
        if not self.staticLoss[v] and self.total[v] > 0 then
            if label[v] == LOSS then
                t0[#t0 + 1] = { rank[v], v, 0, v }
            elseif label[v] == UNKNOWN then
                t1[#t1 + 1] = { stats.safeWords[v], v, 0, v }
            else
                t2[#t2 + 1] = { -rank[v], v, 0, v }
            end
        end
    end
    table.sort(t0, lex4)
    table.sort(t1, lex4)
    table.sort(t2, lex4)
    if self.openProven then
        for _, e in ipairs(t0) do
            local cid = self:_pickOpenClass(e[2])
            if cid then
                self:_pushPool(queue, notes, cids, cid, "race-open-필승",
                               OPEN_WORDS_PER_NODE)
            end
        end
    end
    local keyed, rest = {}, {}
    for i, e in ipairs(t1) do
        local v = e[2]
        local cid = self:_pickOpenClass(v)
        if cid then
            if i <= OPEN_TOPK then
                local a, b, c = self:_raceKey(cid, label, stats,
                                              self.data.avail[cid][1])
                keyed[#keyed + 1] = { a, b, c, cid }
            else
                rest[#rest + 1] = cid
            end
        end
    end
    table.sort(keyed, lex4)
    for _, e in ipairs(keyed) do
        self:_pushPool(queue, notes, cids, e[4], "race-open", OPEN_WORDS_PER_NODE)
    end
    for _, cid in ipairs(rest) do
        self:_pushPool(queue, notes, cids, cid, "race-open", OPEN_WORDS_PER_NODE)
    end
    for _, e in ipairs(t2) do
        local cid = self:_pickOpenClass(e[2])
        if cid then
            self:_pushPool(queue, notes, cids, cid, "race-open-버티기",
                           OPEN_WORDS_PER_NODE)
        end
    end
    return queue, notes, cids
end

function RaceBot:_next()
    local q = self.queue
    while self.qi < #q do
        self.qi = self.qi + 1
        local w = q[self.qi]
        if not self.used[w] and not self.dead[w] then
            self.pending = w
            self.pendingCid = self.queueCid[self.qi]
            self.note = self.queueNote[self.qi]
            return w
        end
    end
    self.pending, self.pendingCid, self.note = nil, nil, nil
    return nil
end

function RaceBot:_inferOppTransition(v)
    local from = self.myLanding
    local bigCid, bigK = nil, 0
    for _, cid in ipairs(self.inC[v]) do
        if self.live[cid] > bigK and availHas(self.data.avail[cid], from) then
            bigCid, bigK = cid, self.live[cid]
        end
    end
    if bigCid then
        self:_consume(bigCid)
        return true
    end
    return false
end

function RaceBot:myTurn(required)
    self.pending = nil
    self.pendingCid = nil
    if required ~= nil then
        local v = self.data.syl2node[required]
        if self.roundFresh and not self.iOpen then
            if v then
                local bigCid, bigK = nil, 0
                for _, cid in ipairs(self.inC[v]) do
                    if self.live[cid] > bigK then
                        bigCid, bigK = cid, self.live[cid]
                    end
                end
                if bigCid then self:_consume(bigCid) end
                self.counters.phantomOpeners = self.counters.phantomOpeners + 1
            end
        elseif self.myLanding ~= nil then
            if v then
                if self:_inferOppTransition(v) then
                    self.counters.oppInferred = self.counters.oppInferred + 1
                else
                    self.counters.unknownTransitions =
                        self.counters.unknownTransitions + 1
                end
            end
        end
        self.roundFresh = false
        if v then
            self.queue, self.queueNote, self.queueCid = self:_buildChainQueue(v)
        else
            self.queue, self.queueNote, self.queueCid = {}, {}, {}
        end
        self.qi = 0
    else
        self.roundFresh = false
        self.queue, self.queueNote, self.queueCid = self:_buildOpenQueue()
        self.qi = 0
    end
    return self:_next()
end

function RaceBot:accepted()
    local w = self.pending
    if not w then return end
    self.used[w] = true
    if self.pendingCid then self:_consume(self.pendingCid) end
    self.myLanding = self.data.syl2node[lastSyl(w)]
    self.pending, self.pendingCid = nil, nil
end

function RaceBot:rejected()
    local w = self.pending
    if w then
        self.dead[w] = true
        self.counters.rejects = self.counters.rejects + 1
    end
    return self:_next()
end

return RaceBot
end)()
-- ---- end racebot.lua ----

-- kt_engine.lua — kt-specific SHELL around the racebot strategy module.
HS = game:GetService("HttpService")
RS = game:GetService("ReplicatedStorage")
LP = game.Players.LocalPlayer
MY = LP.Name

DATA_GIST_BASE = "https://gist.githubusercontent.com/GUMI2029/fecbfae5a7d44423a882002df65de3d2/raw"
RACEBOT_DATA_URL = DATA_GIST_BASE .. "/racebot_data.json"
-- custom DB swap (2026-12-21): racebot_data.json rebuilt from the 8 word-list
-- files (538k-word dict + 필수공격/공격/방어/돌림/주요루트/희귀루트/음절). Bump
-- this on every data swap so warm clients don't serve the old payload.
DATA_CACHE_VERSION = "20261221_customdb_v1"
CACHE_TAG = nil
do
    local h = 5381
    for i = 1, #DATA_GIST_BASE do
        h = (h * 33 + DATA_GIST_BASE:byte(i)) % 16777213
    end
    CACHE_TAG = DATA_CACHE_VERSION .. "_" .. tostring(h)
end
RACEBOT_DATA_CACHE = "kkutu_racebot_data_" .. CACHE_TAG .. ".json"

BOT_ACCOUNTS = {}
if type(BOT_ACCOUNT_NAMES) == "table" then
    for _, name in ipairs(BOT_ACCOUNT_NAMES) do
        if type(name) == "string" and name ~= "" then BOT_ACCOUNTS[name] = true end
    end
end

OPENER_DEAD_LANDINGS = {
    ["룻"] = true, ["밈"] = true, ["욹"] = true, ["낀"] = true,
    ["값"] = true, ["욤"] = true, ["츰"] = true, ["슨"] = true,
    ["늬"] = true,
}
OPENER_BANS_FILE = "kkutu_opener_bans.txt"

function loadOpenerBans()
    if type(readfile) ~= "function" then return end
    local has = (type(isfile) ~= "function") or (pcall(isfile, OPENER_BANS_FILE) and isfile(OPENER_BANS_FILE))
    if not has then return end
    local ok, body = pcall(readfile, OPENER_BANS_FILE)
    if ok and type(body) == "string" then
        for syl in body:gmatch("[^\r\n]+") do
            if #syl >= 3 then OPENER_DEAD_LANDINGS[syl:sub(-3)] = true end
        end
    end
end

function learnOpenerDeadLanding(syl)
    if type(syl) ~= "string" or #syl < 3 then return end
    syl = syl:sub(-3)
    if OPENER_DEAD_LANDINGS[syl] then return end
    OPENER_DEAD_LANDINGS[syl] = true
    if RACE and RACE.data and RACE.data.syl2node then
        local id = RACE.data.syl2node[syl]
        if id then
            OPENER_DEAD_LANDING_NODES = OPENER_DEAD_LANDING_NODES or {}
            OPENER_DEAD_LANDING_NODES[id] = true
        end
    end
    if type(appendfile) == "function" then
        pcall(appendfile, OPENER_BANS_FILE, syl .. "\n")
    elseif type(writefile) == "function" then
        local body = ""
        if type(readfile) == "function" and (type(isfile) ~= "function" or isfile(OPENER_BANS_FILE)) then
            local ok, b = pcall(readfile, OPENER_BANS_FILE); if ok and type(b) == "string" then body = b end
        end
        pcall(writefile, OPENER_BANS_FILE, body .. syl .. "\n")
    end
    print("[race] learned opener-dead landing (server-banned ending): " .. syl)
end

KILL_LEARNING = true
KILL_SOURCES_FILE = "kkutu_kill_sources_" .. DATA_CACHE_VERSION .. ".txt"

function loadKillSources()
    if not (RACE and RACE.killSrc) then return end
    if RACE.data and RACE.data.seed_kill_sources then
        for _, p in ipairs(RACE.data.seed_kill_sources) do RACE.killSrc[p] = true end
    end
    if type(readfile) ~= "function" then return end
    local has = (type(isfile) ~= "function") or (pcall(isfile, KILL_SOURCES_FILE) and isfile(KILL_SOURCES_FILE))
    if not has then return end
    local ok, body = pcall(readfile, KILL_SOURCES_FILE)
    if ok and type(body) == "string" then
        for line in body:gmatch("[^\r\n]+") do
            local id = tonumber(line)
            if id then RACE.killSrc[id] = true end
        end
    end
end

function persistKillSource(p)
    if type(appendfile) == "function" then
        pcall(appendfile, KILL_SOURCES_FILE, tostring(p) .. "\n")
    elseif type(writefile) == "function" then
        local body = ""
        if type(readfile) == "function" and (type(isfile) ~= "function" or isfile(KILL_SOURCES_FILE)) then
            local ok, b = pcall(readfile, KILL_SOURCES_FILE); if ok and type(b) == "string" then body = b end
        end
        pcall(writefile, KILL_SOURCES_FILE, body .. tostring(p) .. "\n")
    end
end

function maybeLearnMidKill(Q)
    if not (KILL_LEARNING and RACE and RACE.learnKills) then return end
    if not RACE.myLanding then return end
    if not (state and state.movesThisRound and state.movesThisRound >= 1) then return end
    local qnode = RACE.data.syl2node and RACE.data.syl2node[Q]
    local structurallyDead = (qnode == nil) or (#(RACE.outC[qnode] or {}) == 0)
    if not structurallyDead then return end
    local p = RACE.myLanding
    if RACE.setHostile then RACE:setHostile() end
    if not RACE.killSrc[p] then
        RACE:learnKill(p)
        persistKillSource(p)
        print("[race] learned mid-kill source node=" .. tostring(p)
            .. " (stuck at dead " .. tostring(Q) .. ")")
    end
end

function RaceBot:cidOf(fromSyl, toSyl)
    local f = self.data.syl2node[fromSyl]
    local t = self.data.syl2node[toSyl]
    if not f or not t then return nil end
    local bigCid, bigK = nil, 0
    for _, cid in ipairs(self.inC[t]) do
        if self.live[cid] > bigK then
            local hit = false
            for _, p in ipairs(self.data.avail[cid]) do
                if p == f then hit = true; break end
            end
            if hit then bigCid, bigK = cid, self.live[cid] end
        end
    end
    return bigCid
end

function RaceBot:consumePair(fromSyl, toSyl)
    local cid = self:cidOf(fromSyl, toSyl)
    if cid then self:_consume(cid); return true end
    return false
end

function RaceBot:pairExists(fromSyl, toSyl)
    local f = self.data.syl2node[fromSyl]
    local t = self.data.syl2node[toSyl]
    if not f or not t then return false end
    for _, cid in ipairs(self.inC[t]) do
        for _, p in ipairs(self.data.avail[cid]) do
            if p == f then return true end
        end
    end
    return false
end

function RaceBot:remainingPair(fromSyl, toSyl)
    local cid = self:cidOf(fromSyl, toSyl)
    return (cid and self.live[cid]) or 0
end

function RaceBot:totalFrom(syl)
    local u = self.data.syl2node[syl]
    return (u and self.total[u]) or 0
end

function RaceBot:pickFor(requiredSyl)
    self.pending = nil
    if requiredSyl ~= nil and requiredSyl ~= "" then
        local v = self.data.syl2node[requiredSyl]
        if v then
            self.queue, self.queueNote, self.queueCid = self:_buildChainQueue(v)
        else
            self.queue, self.queueNote, self.queueCid = {}, {}, {}
        end
    else
        self.queue, self.queueNote, self.queueCid = self:_buildOpenQueue()
    end
    self.qi = 0
    local w = self:_next()
    return w, self.note
end

function RaceBot:noteDead(word)
    if type(word) == "string" and word ~= "" then
        self.dead[word] = true
        self.counters.rejects = self.counters.rejects + 1
    end
end

function RaceBot:noteUsed(word)
    if type(word) == "string" and word ~= "" then self.used[word] = true end
end

function RaceBot:openerBanned(word)
    if type(word) ~= "string" or #word < 3 then return false end
    local target = self.data.syl2node[word:sub(-3)]
    if not target then return false end
    local cid = self:cidOf(word:sub(1, 3), word:sub(-3))
    local selfloop = (cid and self.data.avail[cid][1] == target) and 1 or 0
    local opp = self.total[target] - selfloop
    if opp <= 0 then return true end
    if self.staticLoss[target] then return true end
    if self.openerTraps and self.openerTraps[target] then return true end
    if OPENER_DEAD_LANDING_NODES and OPENER_DEAD_LANDING_NODES[target] then
        return true
    end
    return false
end

function RaceBot:pickForOpener(requiredSyl)
    self.pending = nil
    local poolNode = nil
    if requiredSyl ~= nil and requiredSyl ~= "" then
        poolNode = self.data.syl2node[requiredSyl]
    end
    if poolNode and self.openerPools and self.openerPools[poolNode] then
        for _, w in ipairs(self.openerPools[poolNode]) do
            if not self.used[w] and not self.dead[w] and not self:openerBanned(w) then
                self.pending = w
                self.pendingCid = self:cidOf(w:sub(1, 3), w:sub(-3))
                self.note = "opener-pool"
                return w, self.note
            end
        end
    end
    if requiredSyl ~= nil and requiredSyl ~= "" then
        local v = self.data.syl2node[requiredSyl]
        if v then
            self.queue, self.queueNote, self.queueCid = self:_buildChainQueue(v)
        else
            self.queue, self.queueNote, self.queueCid = {}, {}, {}
        end
    else
        self.queue, self.queueNote, self.queueCid = self:_buildOpenQueue()
    end
    self.qi = 0
    local q = self.queue
    while self.qi < #q do
        self.qi = self.qi + 1
        local w = q[self.qi]
        if not self.used[w] and not self.dead[w] and not self:openerBanned(w) then
            self.pending = w
            self.pendingCid = self.queueCid[self.qi]
            self.note = self.queueNote[self.qi]
            return w, self.note
        end
    end
    self.qi = 0
    local w = self:_next()
    return w, self.note
end

NODE_SYL = {}
RACE = nil

function loadJSON(url, cacheFile)
    if isfile and isfile(cacheFile) then
        local ok, r = pcall(function() return HS:JSONDecode(readfile(cacheFile)) end)
        if ok and type(r) == "table" then return r end
    end
    local ok, body = pcall(function() return game:HttpGet(url) end)
    if ok and body and #body > 10 then
        local ok2, r = pcall(HS.JSONDecode, HS, body)
        if ok2 and type(r) == "table" then
            if writefile then pcall(writefile, cacheFile, body) end
            return r
        end
    end
    return nil
end

do
    local data = loadJSON(RACEBOT_DATA_URL, RACEBOT_DATA_CACHE)
    if type(data) == "table" and type(data.meta) == "table" then
        local ok, inst = pcall(RaceBot.new, data)
        if ok and inst then
            RACE = inst
            for syl, id in pairs(data.syl2node) do
                if not NODE_SYL[id] then NODE_SYL[id] = syl end
            end
            loadOpenerBans()
            OPENER_DEAD_LANDING_NODES = {}
            for syl in pairs(OPENER_DEAD_LANDINGS) do
                local id = data.syl2node[syl]
                if id then OPENER_DEAD_LANDING_NODES[id] = true end
            end
            RACE.learnKills = RACE.learnKills and (KILL_LEARNING ~= false)
            loadKillSources()
            assert(type(data.avail) == "table" and type(data.avail[1]) == "table",
                "racebot_data not refined (no avail[]) — rebuild via export_racebot")
            print("[race] payload ok: model=" .. tostring(data.meta.model)
                .. " nodes=" .. tostring(data.meta.n_nodes)
                .. " classes=" .. tostring(data.meta.n_classes)
                .. " dueum=" .. tostring(data.meta.dueum)
                .. " fp=" .. tostring(data.meta.fingerprint))
        else
            print("[race] FATAL RaceBot.new failed: " .. tostring(inst))
        end
    else
        print("[race] FATAL racebot_data load failed (no data / bad payload)")
    end
end

function canonKey(s)
    if type(s) ~= "string" or s == "" then return s end
    if not RACE then return s end
    local id = RACE.data.syl2node[s]
    return (id and NODE_SYL[id]) or s
end

function getValueOrAttribute(owner, name)
    if not owner then return nil end
    local child = owner:FindFirstChild(name)
    if child then
        local ok, value = pcall(function() return child.Value end)
        if ok and value ~= nil then return value end
    end
    local ok, value = pcall(function() return owner:GetAttribute(name) end)
    if ok then return value end
    return nil
end

function getCurrentTurnPlayer(gd)
    return getValueOrAttribute(gd, "CurrentTurnPlayer")
end

function getStartingLetter(gd)
    local value = getValueOrAttribute(gd, "StartingLetter")
    if type(value) == "string" and value ~= "" then return value end
    return nil
end

function playerNameFromValue(value)
    if typeof(value) == "Instance" and value:IsA("Player") then return value.Name end
    if type(value) == "string" and value ~= "" then return value end
    return nil
end

function isLocalPlayerValue(value)
    if value == LP then return true end
    if typeof(value) == "Instance" and value:IsA("Player") then return value == LP end
    return type(value) == "string" and value == MY
end

function getOpponentNames(gd)
    local names = {}
    local pl = gd and gd:FindFirstChild("Players")
    if not pl then return names end
    for _, v in ipairs(pl:GetChildren()) do
        if v:IsA("ObjectValue") and v.Value and v.Value ~= LP then
            table.insert(names, v.Value.Name)
        end
    end
    return names
end

function hasOpponentBot(gd)
    for _, name in ipairs(getOpponentNames(gd)) do
        if BOT_ACCOUNTS[name] then return true end
    end
    return false
end

function lifeKeyForPlayerValue(v)
    if not v or not v:IsA("ObjectValue") then return nil end
    local value = v.Value
    if typeof(value) == "Instance" and value:IsA("Player") then return value.Name end
    return v.Name
end

function readLifeCount(v)
    if not v or not v:IsA("ObjectValue") then return nil end
    local ok, lives = pcall(function() return v:GetAttribute("Lives") end)
    if ok and type(lives) == "number" then return lives end
    return nil
end

state = {
    gd = nil,
    required_node = nil,
    movesThisRound = 0,
    firstMove = true,
    serial = 0,
    banned = {},
    suggested = {},
    lifeCounts = {},
    lastEdge = nil,
    pendingOwnWord = nil,
    pendingOwnLanding = nil,
    lastTurnOwner = nil,
    turnOpen = false,
    movesAtHandoff = 0,
    awaitingOpener = true,
    pendingRound = false,
    selfLoopPending = false,
    matchRound1 = true,
    onMyTurn = nil,
    onRejectHint = nil,
}

function state.isMyTurn()
    if not state.gd then return false end
    return isLocalPlayerValue(getCurrentTurnPlayer(state.gd))
end

function state.replyCount(word)
    if type(word) ~= "string" or #word < 3 or not RACE then return 0 end
    return RACE:totalFrom(word:sub(-3))
end

function state.resetBanned()
    state.banned = {}
end

function state.snapshotLives()
    local m = {}
    local pl = state.gd and state.gd:FindFirstChild("Players")
    if pl then
        for _, v in ipairs(pl:GetChildren()) do
            local k = lifeKeyForPlayerValue(v)
            local l = readLifeCount(v)
            if k and l then m[k] = l end
        end
    end
    return m
end

function state.ban(word)
    if type(word) == "string" and word ~= "" then
        state.banned[word] = true
        if RACE then RACE:noteDead(word) end
        if state.movesThisRound == 0 and #word >= 3 then
            learnOpenerDeadLanding(word:sub(-3))
        end
    end
end

function state.markSuggested(word)
    if type(word) == "string" and word ~= "" then
        state.suggested[word] = true
        if RACE then RACE:noteUsed(word) end
    end
end

function state.notePlanned(word)
    if type(word) == "string" and word ~= "" then
        state.pendingOwnWord = word
        state.pendingOwnLanding = canonKey(word:sub(-3))
    end
end

function state.poolStats()
    if not RACE then return 0, 0, 0 end
    local dead = 0
    for _ in pairs(RACE.dead) do dead = dead + 1 end
    return RACE.counters.relabels or 0, RACE.counters.negClamped or 0, dead
end

function state.play(node)
    if type(node) ~= "string" or node == "" then return end
    local prev = state.required_node
    if prev then
        if RACE then
            local ok = RACE:consumePair(prev, node)
            if ok == false and KILL_LEARNING and RACE.setHostile and not RACE.hostile
               and not RACE:pairExists(prev, node) then
                RACE:setHostile()
                print("[race] hostile seat: dict-gap live word observed (" .. tostring(prev)
                    .. ">" .. node .. ") — kill-source avoidance ON")
            end
        end
        state.lastEdge = {prev, node}
    end
    state.required_node = node
    state.movesThisRound = state.movesThisRound + 1
    state.firstMove = false
    if state.pendingOwnWord then
        if canonKey(node) == state.pendingOwnLanding then
            if RACE then
                RACE:noteUsed(state.pendingOwnWord)
                RACE.myLanding = RACE.data.syl2node[node]
            end
            state.suggested[state.pendingOwnWord] = true
        end
        state.pendingOwnWord = nil
        state.pendingOwnLanding = nil
    end
    print("[state] play " .. tostring(prev) .. ">" .. node
        .. " moves=" .. state.movesThisRound .. " serial=" .. state.serial)
end

function state.round(reason)
    state.required_node = getStartingLetter(state.gd)
    state.movesThisRound = 0
    state.firstMove = true
    state.pendingOwnWord = nil
    state.pendingOwnLanding = nil
    state.turnOpen = false
    state.movesAtHandoff = 0
    state.pendingRound = false
    state.matchRound1 = false
    if RACE then RACE.myLanding = nil end
    state.awaitingOpener = true
    state.resetBanned()
    state.lifeCounts = state.snapshotLives()
    state.serial = state.serial + 1
    local rl, nc, dead = state.poolStats()
    print("[state] round KEEP-POOL: " .. tostring(reason)
        .. " node=" .. tostring(state.required_node) .. " serial=" .. state.serial
        .. " | relabels=" .. rl .. " clamps=" .. nc .. " dead=" .. dead)
end

function state.reset(reason)
    if RACE then RACE:reset() end
    state.required_node = getStartingLetter(state.gd)
    state.movesThisRound = 0
    state.firstMove = true
    state.suggested = {}
    state.pendingOwnWord = nil
    state.pendingOwnLanding = nil
    state.turnOpen = false
    state.movesAtHandoff = 0
    state.pendingRound = false
    state.matchRound1 = true
    state.awaitingOpener = true
    state.lastTurnOwner = nil
    state.resetBanned()
    state.lifeCounts = state.snapshotLives()
    state.serial = state.serial + 1
    print("[state] RESET (clear pool): " .. tostring(reason)
        .. " node=" .. tostring(state.required_node) .. " serial=" .. state.serial)
end

function state.open_round()
    return state.isMyTurn() and state.movesThisRound == 0
end

RACE_DEAD = {}
RACE_OPENER_SHOWN = {}
RACE_SHOWN = nil
RACE_LAST_PICK_KEY = nil
RACE_REJECT_N = 0

COMMUNITY_RESCUE = {
    ["꽅"] = {"꽅부듸"},
    ["냐"] = {"냐는", "냐니", "냐면서"},
    ["냬"] = {"냬요"},
    ["눔"] = {"눔바니"},
    ["봐"] = {"봐라달이뒤를쫓는다", "봐주지않을거야아야세에리"},
    ["쁘"] = {"쁘띠앙고르", "쁘띠앙고르밀리언즈", "쁘띠첼포도", "쁘사이저"},
    ["셤"] = {"셤김"},
    ["쉘"] = {"쉘몬", "쉘터"},
    ["쎌"] = {"쎌바이오텍"},
    ["얜"] = {"얜타이갱"},
    ["윔"] = {"윔블던선수권대회"},
    ["쿄"] = {"쿄구치역", "쿄시로이공삼공", "쿄코"},
    ["킷"] = {"킷캣"},
    ["탭"] = {"탭댄스", "탭소닉링스타"},
    ["훠"] = {"훠청"},
}
RESCUE_ENABLE = true

function communityRescue(letter)
    if not (RESCUE_ENABLE and RACE) then return nil end
    local ws = COMMUNITY_RESCUE[letter]
    if not ws then return nil end
    for _, rw in ipairs(ws) do
        if not (RACE.used[rw] or RACE.dead[rw]) then
            RACE.dead[rw] = true
            return rw
        end
    end
    return nil
end

-- Absolute last resort, so "단어없음"/no-word NEVER shows as long as the custom
-- DB has ANY unused word starting with `letter`. data.raw_index[syl] is the
-- master word list grouped by first syllable (built straight off the 538k-word
-- dict, independent of the class/live bookkeeping above) -- it's a flat scan,
-- not strategy-aware, so it only fires once pickFor/pickForOpener/community
-- rescue have all already come up empty. One-shot per word, same as rescue.
function rawFallback(letter)
    if not (RACE and RACE.data and RACE.data.raw_index) then return nil end
    local cands = RACE.data.raw_index[letter]
    if not cands then return nil end
    for _, w in ipairs(cands) do
        if not (RACE.used[w] or RACE.dead[w]) then
            RACE.dead[w] = true
            return w
        end
    end
    return nil
end

function racePick(letter)
    if not RACE then return nil, "no-data" end
    local w, why
    if state.movesThisRound == 0 then
        w, why = RACE:pickForOpener(letter)
    else
        w, why = RACE:pickFor(letter)
    end
    if w == nil then
        local rw = communityRescue(letter)
        if rw then
            print("[race] community rescue at dead-end " .. tostring(letter) .. ": " .. rw)
            return rw, "community-rescue"
        end
        if state.movesThisRound > 0 then
            maybeLearnMidKill(letter)   -- opener misses have no myLanding to blame
        end
        local raw = rawFallback(letter)
        if raw then
            print("[race] raw fallback (guaranteed-no-blank) at " .. tostring(letter) .. ": " .. raw)
            return raw, "raw-fallback"
        end
    end
    return w, why
end

gdConns = {}
totalGames = 0

function connectValueObjectChanged(obj, callback)
    local ok, conn = pcall(function()
        return obj:GetPropertyChangedSignal("Value"):Connect(callback)
    end)
    if ok and conn then
        table.insert(gdConns, conn)
    else
        local okC, cc = pcall(function() return obj.Changed:Connect(callback) end)
        if okC and cc then table.insert(gdConns, cc) end
    end
end

function connectValueOrAttributeChanged(gd, name, callback)
    local child = gd:FindFirstChild(name)
    if child then connectValueObjectChanged(child, callback) end
    local ok, attrConn = pcall(function()
        return gd:GetAttributeChangedSignal(name):Connect(callback)
    end)
    if ok and attrConn then table.insert(gdConns, attrConn) end
    local childConn = gd.ChildAdded:Connect(function(added)
        if added.Name == name then
            connectValueObjectChanged(added, callback)
            callback()
        end
    end)
    table.insert(gdConns, childConn)
end

function checkSelfLoopHandoff(leaving)
    if state.selfLoopPending then return end
    state.selfLoopPending = true
    local baseline = state.movesThisRound
    local serialAt = state.serial
    local ownerAt = state.lastTurnOwner
    task.delay(0.15, function()
        state.selfLoopPending = false
        if not state.gd or state.serial ~= serialAt then return end
        if state.pendingRound then return end
        if state.lastTurnOwner ~= ownerAt then return end
        if state.movesThisRound <= baseline then
            local x = state.required_node
            if x and RACE and RACE:remainingPair(x, x) > 0 then
                RACE:consumePair(x, x)
                state.movesThisRound = state.movesThisRound + 1
                state.lastEdge = {x, x}
                print("[state] self-loop inferred " .. x .. ">" .. x
                    .. " by=" .. tostring(leaving) .. " moves=" .. state.movesThisRound)
                if state.pendingOwnWord then
                    if state.pendingOwnLanding == canonKey(x) then
                        RACE:noteUsed(state.pendingOwnWord)
                        state.suggested[state.pendingOwnWord] = true
                    end
                    state.pendingOwnWord = nil
                    state.pendingOwnLanding = nil
                end
            end
        end
        state.movesAtHandoff = state.movesThisRound
        refreshTurn()
    end)
end

function refreshTurn()
    if not state.gd then return end
    local cur = getCurrentTurnPlayer(state.gd)
    local owner = playerNameFromValue(cur)
    if owner and owner ~= state.lastTurnOwner then
        local leaving = state.lastTurnOwner
        state.lastTurnOwner = owner
        if state.turnOpen and leaving then
            if state.movesThisRound > state.movesAtHandoff then
                state.movesAtHandoff = state.movesThisRound
            else
                checkSelfLoopHandoff(leaving)
                state.turnOpen = true
                return
            end
        else
            state.movesAtHandoff = state.movesThisRound
        end
        state.turnOpen = true
    end
    if isLocalPlayerValue(cur) then
        guiSet("turn", " T:" .. tostring(getStartingLetter(state.gd) or state.required_node or "?"))
        if state.onMyTurn then state.onMyTurn() end
    else
        guiSet("word", "")
        guiSet("turn", " W:" .. tostring(playerNameFromValue(cur) or "?"))
    end
end

function onLetterChanged()
    if not state.gd then return end
    local nl = getStartingLetter(state.gd)
    if not nl then return end
    if state.required_node == nil then
        state.required_node = nl
        state.awaitingOpener = false
    elseif state.awaitingOpener then
        print("[state] opener prompt capture " .. tostring(state.required_node)
            .. " -> " .. nl .. " (no consume)")
        state.required_node = nl
        state.awaitingOpener = false
    elseif nl ~= state.required_node then
        state.play(nl)
    end
    refreshTurn()
end

function handleLifeCountChanged(v)
    local key = lifeKeyForPlayerValue(v)
    local lives = readLifeCount(v)
    if not key or lives == nil then return end
    local prev = state.lifeCounts[key]
    state.lifeCounts[key] = lives
    print("[state] life " .. tostring(key) .. " " .. tostring(prev) .. "->" .. tostring(lives))
    if prev == nil or lives >= prev then return end
    state.pendingRound = true
    task.defer(function()
        if not state.gd then return end
        state.round("life lost:" .. tostring(key))
        refreshTurn()
    end)
end

function hookGameData(gd)
    for _, c in ipairs(gdConns) do pcall(c.Disconnect, c) end
    gdConns = {}
    state.gd = gd
    state.reset("hook new table")
    guiSet("turn", " in game")
    if hasOpponentBot(gd) then guiSet("status", " bot opponent") end

    connectValueOrAttributeChanged(gd, "StartingLetter", onLetterChanged)
    connectValueOrAttributeChanged(gd, "CurrentTurnPlayer", refreshTurn)

    local pl = gd:FindFirstChild("Players")
    if pl then
        local function watchPlayer(v)
            if v:IsA("ObjectValue") then
                local c = v:GetAttributeChangedSignal("Lives"):Connect(function()
                    handleLifeCountChanged(v)
                end)
                table.insert(gdConns, c)
            end
        end
        for _, v in ipairs(pl:GetChildren()) do watchPlayer(v) end
        local cAdd = pl.ChildAdded:Connect(function(v)
            watchPlayer(v)
            if v:IsA("ObjectValue") and v.Value and BOT_ACCOUNTS[v.Value.Name] then
                guiSet("status", " bot opponent")
            end
        end)
        table.insert(gdConns, cAdd)
    end

    local cAnc = gd.AncestryChanged:Connect(function()
        if not gd.Parent then
            for _, c in ipairs(gdConns) do pcall(c.Disconnect, c) end
            gdConns = {}; state.gd = nil
            guiSet("turn", " waiting")
        end
    end)
    table.insert(gdConns, cAnc)

    refreshTurn()
end

function findMyGameData()
    local world = workspace:FindFirstChild("World")
    if not world then return nil end
    local scriptable = world:FindFirstChild("Scriptable")
    if not scriptable then return nil end
    local gt = scriptable:FindFirstChild("GameTable")
    if not gt then return nil end
    for _, mode in ipairs(gt:GetChildren()) do
        if mode:IsA("Folder") then
            for _, tableModel in ipairs(mode:GetChildren()) do
                if tableModel:IsA("Model") then
                    local gd = tableModel:FindFirstChild("GameData")
                    if gd then
                        local pl = gd:FindFirstChild("Players")
                        if pl then
                            for _, v in ipairs(pl:GetChildren()) do
                                if v:IsA("ObjectValue") and v.Value == LP then return gd end
                            end
                        end
                    end
                end
            end
        end
    end
    return nil
end

if type(guiSet) ~= "function" then
    function guiSet(_, _) end
end
-- ===ENGINE_END===

--========================= POSTLUDE (slow-specific: display + GUI + boot) =========================
RACE_BOOK_ON = true

state.onMyTurn = function()
    local letter = state.required_node or getStartingLetter(state.gd)
    if type(letter) ~= "string" or letter == "" then
        guiSet("word", "")
        guiSet("status", " no prompt")
        print("[race] my turn but NO PROMPT (required_node nil)")
        return
    end
    local key = state.serial .. ":" .. state.movesThisRound .. ":" .. letter
        .. ":" .. tostring(RACE_REJECT_N)
    if key == RACE_LAST_PICK_KEY and RACE_SHOWN then
        return
    end
    RACE_LAST_PICK_KEY = key
    local t0 = os.clock()
    local w, note = racePick(letter)
    local ms = math.floor((os.clock() - t0) * 1000)
    if w then
        state.notePlanned(w)
        RACE_SHOWN = w
        guiSet("word", w)
        guiSet("status", " " .. tostring(note) .. " | 상대 " .. state.replyCount(w))
        print("[race] pick s=" .. state.serial .. " mv=" .. state.movesThisRound
            .. " '" .. letter .. "' -> " .. w .. " [" .. tostring(note)
            .. "] opp=" .. state.replyCount(w)
            .. " land=" .. canonKey(w:sub(-3)) .. " " .. ms .. "ms")
    else
        RACE_SHOWN = nil
        guiSet("word", "")
        guiSet("status", " no word: " .. tostring(letter))
        print("[race] NO WORD s=" .. state.serial .. " mv="
            .. state.movesThisRound .. " prompt='" .. tostring(letter)
            .. "' " .. ms .. "ms")
    end
end

state.onRejectHint = function()
    local rejected = RACE_SHOWN
    if rejected then
        state.ban(rejected)
        RACE_DEAD[rejected] = true
        RACE_SHOWN = nil
    end
    RACE_REJECT_N = RACE_REJECT_N + 1
    local dead = 0
    for _ in pairs(RACE_DEAD) do dead = dead + 1 end
    print("[race] REJECTED '" .. tostring(rejected) .. "' deadTotal=" .. dead
        .. " -> repick")
    state.onMyTurn()
end

GUI_STATUS = {}

function guiSet(key, val)
    if GUI_STATUS[key] then pcall(function() GUI_STATUS[key].Text = val end) end
end

function advanceHint()
    if state.onRejectHint then
        state.onRejectHint()
    else
        guiSet("status", " (no strategy plugged in)")
    end
end

function makeGUI()
    local pg = LP:WaitForChild("PlayerGui")
    local old = pg:FindFirstChild("KkutuBotGui")
    if old then old:Destroy() end
    local sg = Instance.new("ScreenGui")
    sg.Name = "KkutuBotGui"; sg.ResetOnSpawn = false; sg.ZIndexBehavior = Enum.ZIndexBehavior.Sibling; sg.Parent = pg
    local frame = Instance.new("Frame")
    frame.Size = UDim2.new(0, 240, 0, 210); frame.Position = UDim2.new(0, 12, 0, 12)
    frame.BackgroundColor3 = Color3.fromRGB(18, 18, 26); frame.BackgroundTransparency = 0.15
    frame.BorderSizePixel = 0; frame.Active = true; frame.Draggable = true; frame.Parent = sg
    Instance.new("UICorner", frame).CornerRadius = UDim.new(0, 8)
    local stroke = Instance.new("UIStroke", frame); stroke.Color = Color3.fromRGB(100, 80, 200); stroke.Thickness = 1.5
    local function lbl(p, s, t, c, fs)
        local l = Instance.new("TextLabel", frame); l.Position = p; l.Size = s; l.BackgroundTransparency = 1; l.Text = t
        l.TextColor3 = c or Color3.fromRGB(220, 220, 220); l.TextSize = fs or 13; l.Font = Enum.Font.GothamBold
        l.TextXAlignment = Enum.TextXAlignment.Left; return l
    end
    lbl(UDim2.new(0, 10, 0, 6), UDim2.new(1, -50, 0, 20), "kkutu bot v2", Color3.fromRGB(160, 130, 255))
    local badge = lbl(UDim2.new(1, -46, 0, 6), UDim2.new(0, 40, 0, 18), "HINT", Color3.fromRGB(255, 220, 100), 11)
    badge.TextXAlignment = Enum.TextXAlignment.Right
    local sep = Instance.new("Frame", frame); sep.Size = UDim2.new(1, -16, 0, 1); sep.Position = UDim2.new(0, 8, 0, 32)
    sep.BackgroundColor3 = Color3.fromRGB(70, 60, 100); sep.BorderSizePixel = 0
    GUI_STATUS.turn = lbl(UDim2.new(0, 10, 0, 40), UDim2.new(1, -12, 0, 18), "waiting", Color3.fromRGB(180, 180, 255), 12)
    GUI_STATUS.word = lbl(UDim2.new(0, 10, 0, 60), UDim2.new(1, -16, 0, 56), "", Color3.fromRGB(255, 220, 100))
    GUI_STATUS.word.TextScaled = true
    GUI_STATUS.word.TextXAlignment = Enum.TextXAlignment.Center
    GUI_STATUS.word.TextYAlignment = Enum.TextYAlignment.Center
    GUI_STATUS.status = lbl(UDim2.new(0, 10, 0, 122), UDim2.new(1, -12, 0, 18), "started", Color3.fromRGB(120, 220, 120), 12)
    GUI_STATUS.streak = lbl(UDim2.new(0, 10, 0, 142), UDim2.new(1, -12, 0, 18), "G0", Color3.fromRGB(255, 180, 60), 12)
    local fbBtn = Instance.new("TextButton", frame)
    fbBtn.Position = UDim2.new(0, 10, 0, 166); fbBtn.Size = UDim2.new(1, -20, 0, 30)
    fbBtn.BackgroundColor3 = Color3.fromRGB(120, 60, 60); fbBtn.BorderSizePixel = 0
    fbBtn.Text = "거부됨 → 다음 단어"; fbBtn.TextColor3 = Color3.fromRGB(255, 230, 230)
    fbBtn.TextSize = 13; fbBtn.Font = Enum.Font.GothamBold; fbBtn.AutoButtonColor = true
    Instance.new("UICorner", fbBtn).CornerRadius = UDim.new(0, 6)
    fbBtn.Activated:Connect(advanceHint)
    lbl(UDim2.new(0, 10, 0, 204), UDim2.new(1, -12, 0, 16), "manual seat | hint only", Color3.fromRGB(100, 100, 130), 11)
end

RACEBOT_GEN = (RACEBOT_GEN or 0) + 1
local MY_GEN = RACEBOT_GEN
if RACEBOT_ROUNDEND_CONN then pcall(RACEBOT_ROUNDEND_CONN.Disconnect, RACEBOT_ROUNDEND_CONN) end

do
    local Remotes = RS:WaitForChild("Remotes", 15)
    local rRoundEnd = Remotes and Remotes:FindFirstChild("PlayGameResultEffect")
    if rRoundEnd then
        RACEBOT_ROUNDEND_CONN = rRoundEnd.OnClientEvent:Connect(function()
            totalGames = totalGames + 1
            guiSet("streak", "G" .. totalGames)
            if state.gd then state.reset("round end (game over)") end
            guiSet("turn", " waiting")
        end)
    end
end

task.spawn(function()
    while RACEBOT_GEN == MY_GEN do
        local gd = findMyGameData()
        if gd and gd ~= state.gd then
            hookGameData(gd)
            guiSet("status", " connected")
        elseif not gd and state.gd then
            for _, c in ipairs(gdConns) do pcall(c.Disconnect, c) end
            gdConns = {}; state.gd = nil
            guiSet("turn", " waiting")
        end
        task.wait(1.5)
    end
end)

makeGUI()
do
    local boot = findMyGameData()
    if boot then hookGameData(boot) end
end
print("[bot] ready " .. MY)
print("[state] BUILD=slow-v2-race (observe-only; residual-relabel race strategy, counts="
    .. (RACE_TRUECOUNTS and "TRUE" or "approx") .. ")")
