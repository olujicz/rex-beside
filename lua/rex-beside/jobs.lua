-- rex-beside: Detached jobs. A job pane only displays a job folder (see
-- bin/beside --_job); the job outlives the pane, so it is tracked by its
-- folder and its label is protected while it runs.
local core = require("rex-beside.core")
local I = core.I

-- True while the entry's job folder is kept: until its result is collected
-- (beside --wait removes kind).
function I.job_known(entry)
    local dir = entry and entry.job_dir
    return dir ~= nil and I.file_exists(dir .. "/kind")
end

-- True while the entry's job has started and not written its status.
function I.job_running(entry)
    return I.job_known(entry) and not I.file_exists(entry.job_dir .. "/status")
end

-- The job's exit status, or nil while it runs.
function I.job_status(entry)
    local file = entry.job_dir and io.open(entry.job_dir .. "/status", "r")
    if not file then return nil end
    local text = file:read("*a")
    file:close()
    return tonumber(text:match("%d+"))
end

-- The state and detail line of a job whose pane is closed.
function I.job_pane_state(entry)
    if I.job_running(entry) then return "detached", "Running; its pane is closed" end
    local code = I.job_status(entry)
    local wait = "; beside --wait " .. (entry.label or "")
    if code == 0 then return "done", "Finished, unread" .. wait end
    return "error", ("Exit %s, unread"):format(code or "?") .. wait
end

-- True while a job labelled label is still running in the tab.
function I.label_job_running(st, label)
    for id, entry in pairs(st.tab) do
        if st.blocks[id].label == label and I.job_running(entry) then return true end
    end
    for _, entry in ipairs(st.jobs) do
        if entry.label == label and I.job_running(entry) then return true end
    end
    return false
end

-- The message for a label whose job is still running.
function I.job_running_message(label)
    return ("the %s pane is following a command that is still running;"):format(label)
        .. (" wait for it with beside --wait %s"):format(label)
end

-- Raises when a job labelled label is still running in the tab.
function I.check_label_free(st, label)
    if I.label_job_running(st, label) then
        error(I.job_running_message(label) .. ", or use another label", 0)
    end
end

-- The caller's tab: this label's checks, opening nothing.
function I.job_check(ctx, label)
    local st = I.tab_state(ctx)
    I.check_label_free(st, label)
    I.replace_ids(st, label)
    return {}
end

function I.job_show(ctx, args)
    local block_id, note = I.open_beside(ctx, {
        label = args.label,
        argv = { "/bin/sh", I.follow_script, args.job_dir },
        wrap = true,
        keep = true,
        cwd = args.cwd,
        place = args.place,
        fields = { job_dir = args.job_dir, label = args.label },
    })
    return { block_id = block_id, note = note }
end

-- The folder of the newest job labelled label in the caller's tab.
function I.job_find(ctx, label)
    local st = I.tab_state(ctx)
    local jobs = {}
    for _, entry in ipairs(st.jobs) do
        jobs[entry] = entry.label
    end
    for id, entry in pairs(st.tab) do
        jobs[entry] = st.blocks[id].label
    end
    for i = #st.entries, 1, -1 do
        local entry = st.entries[i]
        if jobs[entry] == label and I.job_known(entry) then return { job_dir = entry.job_dir } end
    end
    error(("no command labelled %s that rex-beside started in this tab"):format(label), 0)
end
