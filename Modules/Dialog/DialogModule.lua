--[[
    Copyright (C) 2024-2026 GurliGebis

    This program is free software; you can redistribute it and/or modify
    it under the terms of the GNU General Public License as published by
    the Free Software Foundation; either version 3 of the License, or
    (at your option) any later version.

    This program is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
    GNU General Public License for more details.

    You should have received a copy of the GNU General Public License along
    with this program; if not, write to the Free Software Foundation, Inc.,
    51 Franklin Street, Fifth Floor, Boston, MA 02110-1301 USA.
]]

local addonName, _ = ...
local PasteNG = LibStub("AceAddon-3.0"):GetAddon(addonName)
local DialogModule = PasteNG:NewModule("DialogModule", "AceConsole-3.0", "AceEvent-3.0", "AceComm-3.0")
local DBModule = PasteNG:GetModule("DBModule")
local ConfigModule = PasteNG:GetModule("ConfigModule")
local MinimapModule = PasteNG:GetModule("MinimapModule")
local AceSerializer = LibStub("AceSerializer-3.0")

local L = LibStub("AceLocale-3.0"):GetLocale(addonName)

local AceGUI = LibStub("AceGUI-3.0")

local messagePrefixes = {
    PASTENG_SHARE = "PASTENG_SHARE",
    PASTENG_PRESENCE = "PASTENG_PRESENCE"
}

-- Actual chat type keywords accepted by SendChatMessage/C_ChatInfo.SendChatMessage.
-- These must NOT be confused with the localized Blizzard globals (CHAT_MSG_SAY, CHAT_MSG_GUILD, etc.)
-- which are only meant to be used as display labels in the UI.
local CHAT_TYPE_SAY = "SAY"
local CHAT_TYPE_YELL = "YELL"
local CHAT_TYPE_PARTY = "PARTY"
local CHAT_TYPE_GUILD = "GUILD"
local CHAT_TYPE_OFFICER = "OFFICER"
local CHAT_TYPE_RAID = "RAID"
local CHAT_TYPE_RAID_WARNING = "RAID_WARNING"
local CHAT_TYPE_INSTANCE_CHAT = "INSTANCE_CHAT"
local CHAT_TYPE_WHISPER = "WHISPER"
local CHAT_TYPE_BN_WHISPER = "BN_WHISPER"

local function GetPartyMembers()
    local numberOfMembers = GetNumGroupMembers()
    local lookupType

    if not IsInGroup() or numberOfMembers == 0 then
        return {}
    elseif IsInRaid() then
        lookupType = "raid"
    else
        lookupType = "party"
    end

    local result = {}

    local playerName = GetUnitName("player")

    for i = 1, numberOfMembers do
        local name = GetUnitName(lookupType..i, true)

        if name ~= playerName then
            tinsert(result, name)
        end
    end

    return result
end

-- Records which saved (or deleted) paste is loaded, and locks the editor for deleted pastes.
function DialogModule:SetCurrentPaste(name, isDeleted)
    self.CurrentPasteName = name
    self.CurrentPasteIsDeleted = isDeleted
    self.TextBox.editBox:SetEnabled(not isDeleted)
end

local function DoPasteSave(name, data)
    DBModule:SavePaste(name, data)
    DialogModule:SetCurrentPaste(name, false)
    DialogModule:UpdateTitle()
    DialogModule:RefreshLoadDeleteButtons()
    DialogModule:RefreshExportButton()
end

do
    local isPastedAllowed = false
    local hasShownUpdateNotification = false
    local addonPresence = {}

    function DialogModule:AnnouncePresence()
        if DBModule:GetValue("disable_announcements") then
            return
        end

        local target

        -- Sometimes, when joining an instance, AnnouncePresence is called before the party is fully formed.
        -- To prevent issues with "You aren't in a party", we make sure we are at least 2 members of the group.
        if not IsInGroup() or GetNumGroupMembers() < 2 then
            return
        end

        if IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then
            target = CHAT_TYPE_INSTANCE_CHAT
        elseif IsInRaid() then
            target = CHAT_TYPE_RAID
        else
            target = CHAT_TYPE_PARTY
        end

        self:SendCommMessage(messagePrefixes.PASTENG_PRESENCE, PasteNG.Version, target)
    end

    local function GetTextBoxHeader()
        if IsWindowsClient() then
            return string.format(L["Use %s to paste the clipboard into this box"], L["Control-V"])
        elseif IsMacClient() then
            return string.format(L["Use %s to paste the clipboard into this box"], L["Command-V"])
        else
            return string.format(L["Use %s to paste the clipboard into this box"], L["System paste shortcut"])
        end
    end

    local function CleanupText(text)
        -- Convert all versions of line breaks to '\n'
        text = string.gsub(text, "\r\n?", "\n")

        -- Remove empty lines by replacing any sequence of a newline followed by optional whitespace and another newline with a single newline
        text = string.gsub(text, "\n%s*\n", "\n")

        -- Remove leading whitespace followed by a newline at the start of the text
        text = string.gsub(text, "^%s*\n", "")

        -- Remove trailing newline followed by whitespace at the end of the text
        text = string.gsub(text, "\n%s*$", "")

        -- Ensure that any newline surrounded by whitespace is replaced with a single newline
        text = string.gsub(text, "%s*\n%s*", "\n")

        return text
    end

    function DialogModule:UpdateFooter()
        -- Get the text from the textbox and clean it up.
        local cleanedText = CleanupText(DialogModule.TextBox:GetText())

        -- Count the number of line breaks and characters.
        local lineCount = select(2, string.gsub(cleanedText, "\n", ""))
        local charCount = #cleanedText - lineCount

        -- If there is any text at all, the line count should be increased by 1.
        -- So if no text, we have 0 lines, but if we have any, we add 1, since there are no linebreak in front of the first line.
        if charCount > 0 then
            lineCount = lineCount + 1

            if not DialogModule.CurrentPasteIsDeleted then
                DialogModule.SaveButton:Enable()
                DialogModule.SaveAsButton:Enable()
            else
                DialogModule.SaveButton:Disable()
                DialogModule.SaveAsButton:Disable()
            end

            DialogModule.ClearButton:Enable()
        else
            DialogModule.SaveButton:Disable()
            DialogModule.SaveAsButton:Disable()
            DialogModule.ClearButton:Disable()
        end

        -- Set the footer status text.
        DialogModule.PasteDialog:SetStatusText(string.format("%d %s, %d %s", lineCount, L["lines"], charCount, L["characters"]))
    end

    function DialogModule:UpdateTitle()
        local baseTitle = string.format("%s %s", PasteNG.Name, PasteNG.Version)

        if DialogModule.CurrentPasteName then
            if DialogModule.CurrentPasteIsDeleted then
                DialogModule.PasteDialog:SetTitle(string.format("%s - %s [%s]", baseTitle, DialogModule.CurrentPasteName, L["Deleted"]))
            else
                DialogModule.PasteDialog:SetTitle(string.format("%s - %s", baseTitle, DialogModule.CurrentPasteName))
            end
        else
            DialogModule.PasteDialog:SetTitle(baseTitle)
        end
    end

    local function RefreshTargetDropdown(dropdown)
        local targetDropdown = dropdown or DialogModule.TargetDropdown

        -- Default targets, always there.
        -- NOTE: The keys are the actual chat type keywords accepted by SendChatMessage,
        -- while the values are the localized Blizzard globals used only as display labels.
        local targets = {
            [CHAT_TYPE_SAY] = CHAT_MSG_SAY,
            [CHAT_TYPE_YELL] = CHAT_MSG_YELL,
            [CHAT_TYPE_WHISPER] = CHAT_MSG_WHISPER_INFORM,
        }

        -- Check and add optional targets
        local function addTarget(condition, key, label)
            if condition then
                targets[key] = label
            end
        end

        -- Are we connected to battle net chat? (sometimes this goes offline, so better to check)
        addTarget(BNFeaturesEnabledAndConnected(), CHAT_TYPE_BN_WHISPER, BN_WHISPER)

        -- Are we in a group?
        addTarget(GetNumGroupMembers() > 0, CHAT_TYPE_PARTY, CHAT_MSG_PARTY)

        -- Are we in a raid?
        addTarget(IsInRaid(), CHAT_TYPE_RAID, CHAT_MSG_RAID)

        -- Are we are in a raid group, and are we the Leader or Assistant?
        addTarget(IsInRaid() and (UnitIsGroupLeader("player") or UnitIsGroupAssistant("player")), CHAT_TYPE_RAID_WARNING, CHAT_MSG_RAID_WARNING)

        -- Are we in an instance? (dungeon, raid, scenario etc)
        addTarget(IsInGroup(LE_PARTY_CATEGORY_INSTANCE), CHAT_TYPE_INSTANCE_CHAT, INSTANCE_CHAT)

        -- Are we in a guild?
        addTarget(IsInGuild(), CHAT_TYPE_GUILD, CHAT_MSG_GUILD)
        addTarget(IsInGuild(), CHAT_TYPE_OFFICER, CHAT_MSG_OFFICER)

        -- If the drop down isn't open, we can set the targets (we don't want to override it while it is open)
        if not targetDropdown.open then
            -- Set targets for the drop down.
            targetDropdown:SetList(targets)

            -- Set the current target to the one stored in the settings.
            -- If the one stored in the settings isn't available, we default to SAY.
            local previousSelectedTarget = DBModule:GetValue("selected_target")
            local targetValue = targets[previousSelectedTarget] and previousSelectedTarget or CHAT_TYPE_SAY

            targetDropdown:SetValue(targetValue)
            DBModule:SetValue("selected_target", targetValue)
        end

        return targets
    end

    function DialogModule:RefreshLoadDeleteButtons()
        local anySavedPastes = DBModule:AnySavedPastes()
        local anyDeletedPastes = DBModule:AnyDeletedPastes()

        if anySavedPastes or anyDeletedPastes then
            DialogModule.LoadButton:Enable()
        else
            DialogModule.LoadButton:Disable()
        end

        if DialogModule.CurrentPasteIsDeleted then
            DialogModule.DeleteButton:SetText(L["Undelete"])
            DialogModule.DeleteButton:Enable()
        else
            DialogModule.DeleteButton:SetText(L["Delete"])

            if anySavedPastes then
                DialogModule.DeleteButton:Enable()
            else
                DialogModule.DeleteButton:Disable()
            end
        end
    end

    function DialogModule:RefreshExportButton()
        if not DialogModule.ExportButton then
            return
        end

        -- Export button is enabled if there are saved pastes
        local anySavedPastes = DBModule:AnySavedPastes()
        if anySavedPastes then
            DialogModule.ExportButton:Enable()
        else
            DialogModule.ExportButton:Disable()
        end
    end

    local function SetPasteButtonStatus(enabled)
        DialogModule.PasteButton:SetEnabled(enabled)
        DialogModule.PasteCloseButton:SetEnabled(enabled)

        isPastedAllowed = enabled
    end

    function DialogModule:RefreshPasteCloseButtons()
        local SetButtonStatus = SetPasteButtonStatus

        local text = DialogModule.TextBox:GetText()

        if not text or text == "" then
            -- If no text is in the textbox, we disable the buttons.
            SetButtonStatus(false)
            return
        end

        local selectedTarget = DBModule:GetValue("selected_target")

        if selectedTarget == CHAT_TYPE_WHISPER or selectedTarget == CHAT_TYPE_BN_WHISPER then
            local targetName = DBModule:GetValue("selected_whisper_target")

            if not targetName or targetName == "" then
                -- If no target name is set, we disable the buttons.
                SetButtonStatus(false)
                return
            end
        end

        -- Everything is fine, so we enable the buttons.
        SetButtonStatus(true)
    end

    function DialogModule:RefreshShareButton()
        -- Avoid building the member list (and many unit API calls) just to know if anyone else is in the group.
        local hasOtherMembers = IsInGroup() and GetNumGroupMembers() > 1

        local sharingEnabled = DBModule:GetValue("enable_sharing")

        if hasOtherMembers and isPastedAllowed and sharingEnabled then
            DialogModule.ShareButton:SetEnabled(true)
        else
            DialogModule.ShareButton:SetEnabled(false)
        end
    end

    -- The slash command hash only needs to be refreshed once per paste, not once per line.
    local slashHashStale = true

    local function ExecuteSlashCommand(text)
        local cmd, args = text:match("^(/[^%s]+)%s*(.*)")
        if not cmd then return end
        cmd = strupper(cmd)

        if slashHashStale then
            -- Ensure hash_SlashCmdList is up to date (lazily populated by Blizzard)
            -- ChatFrameUtil only exists on newer clients; older ones use the global function.
            local importAllListsToHash = (ChatFrameUtil and ChatFrameUtil.ImportAllListsToHash) or ChatFrame_ImportAllListsToHash

            if importAllListsToHash then
                importAllListsToHash()
            end

            slashHashStale = false
        end

        local handler = hash_SlashCmdList and hash_SlashCmdList[cmd]
        if handler then
            handler(strtrim(args))
        end
    end

    local function InternalSendChatMessageWrapper(message, chatType, target)
        if C_ChatInfo.SendChatMessage then
            C_ChatInfo.SendChatMessage(message, chatType, nil, target)
        else
            SendChatMessage(message, chatType, nil, target)
        end
    end

    function DialogModule:SendPaste(text, target)
        slashHashStale = true

        -- Battle.net account lookup is done once per paste, not once per line.
        local bnetAccountID
        local bnetLookupDone = false

        -- Wrapper function to handle different types of chat messages
        local function SendChatMessageWrapper(message, chatType, target)
            if chatType == CHAT_TYPE_BN_WHISPER then
                if not bnetLookupDone then
                    bnetLookupDone = true
                    bnetAccountID = BNet_GetBNetIDAccount(target)

                    if not bnetAccountID then
                        StaticPopup_Show("PASTENG_BATTLE_NET_FRIEND_NOT_FOUND")
                    end
                end

                if not bnetAccountID then
                    return
                end

                if C_BattleNet.SendWhisper then
                    -- Midnight Pre-Patch and later
                    C_BattleNet.SendWhisper(bnetAccountID, message)
                else
                    -- Legacy
                    BNSendWhisper(bnetAccountID, message)
                end
            else
                InternalSendChatMessageWrapper(message, chatType, target)
            end
        end

        -- Function to split a line if it exceeds the maximum length
        local function SplitLineIfTooLong(line)
            if line:find("^/%w") then
                -- If the line starts with a forward slash, we shouldn't try to split it up
                return { line }
            end

            local max_length = 250
            local result = {}
            local current_line = ""

            for word in line:gmatch("%S+") do
                if #current_line + #word + 1 > max_length then
                    table.insert(result, current_line)
                    current_line = word
                else
                    if #current_line > 0 then
                        current_line = current_line .. " " .. word
                    else
                        current_line = word
                    end
                end
            end

            if #current_line > 0 then
                table.insert(result, current_line)
            end

            return result
        end

        local targets = RefreshTargetDropdown()
        local selectedTarget = target or DBModule:GetValue("selected_target")

        if not targets[selectedTarget] then
            PasteNG:Print(L["You cannot send to that channel right now"])
            return
        end

        -- Clean up the text, removing whitespaces and empty lines.
        local message = CleanupText(text or DialogModule.TextBox:GetText())

        -- Split the message into lines.
        local lines = { strsplit("\n", message) }

        -- Reverse the order of lines if shift key is held down
        if IsShiftKeyDown() then
            local reversedLines = {}

            for i = #lines, 1, -1 do
                table.insert(reversedLines, lines[i])
            end

            lines = reversedLines
        end

        -- Filter out comment lines (lines starting with ##) if the setting is enabled
        if DBModule:GetValue("ignore_comment_lines") then
            local filteredLines = {}

            for _, line in ipairs(lines) do
                if not line:find("^##") then
                    table.insert(filteredLines, line)
                end
            end

            lines = filteredLines
        end

        -- Define delay to use for pasting into guild chat.
        local delay = 0

        -- Look up the target, if we are to whisper someone.
        local target = (selectedTarget == CHAT_TYPE_BN_WHISPER or selectedTarget == CHAT_TYPE_WHISPER) and DBModule:GetValue("selected_whisper_target") or nil

        for _, line in ipairs(lines) do
            local splitLines = SplitLineIfTooLong(line)

            for _, splitLine in ipairs(splitLines) do
                if splitLine:find("^/%w") then
                    -- The current line starts with a forward slash, so execute it as a slash command.
                    ExecuteSlashCommand(splitLine)
                elseif selectedTarget ~= CHAT_TYPE_GUILD then
                    SendChatMessageWrapper(splitLine, selectedTarget, target)
                else
                    -- Guild chat has to use a delay for some reason.
                    C_Timer.After(delay, function() SendChatMessageWrapper(splitLine, selectedTarget, target) end)
                    delay = delay + 0.25
                end
            end
        end
    end

    local function EnableMenuScrolling(rootDescription)
        -- Enable scrolling for the menu, so it doesn't overflow the screen.

        local extent = 20;
        local maxCharacters = 16;
        local maxScrollExtent = extent * maxCharacters;
        rootDescription:SetScrollMode(maxScrollExtent);
    end

    local function LoadButton_OnClick()
        local function LoadPaste(name, isDeleted)
            local text

            if isDeleted then
                text = DBModule:LoadDeletedPaste(name)
            else
                text = DBModule:LoadPaste(name)
            end

            if text then
                DialogModule.TextBox:SetText(text)
                DialogModule:SetCurrentPaste(name, isDeleted)

                DialogModule:UpdateFooter()
                DialogModule:UpdateTitle()
                DialogModule:RefreshLoadDeleteButtons()
            end
        end

        MenuUtil.CreateContextMenu(UIParent, function(_, rootDescription)
            EnableMenuScrolling(rootDescription)

            local savedPastes = DBModule:ListSavedPastes()

            if #savedPastes > 0 then
                rootDescription:CreateTitle(L["Select paste to load"])

                for _, savedPaste in ipairs(savedPastes) do
                    rootDescription:CreateButton(savedPaste, function()
                        LoadPaste(savedPaste, false)
                        DialogModule:RefreshPasteCloseButtons()
                    end)
                end
            end

            local deletedPastes = DBModule:ListDeletedPastes()

            if #deletedPastes > 0 then
                rootDescription:CreateTitle(L["Deleted pastes"])

                for _, deletedPaste in ipairs(deletedPastes) do
                    rootDescription:CreateButton(deletedPaste, function()
                        LoadPaste(deletedPaste, true)
                        DialogModule:RefreshPasteCloseButtons()
                    end)
                end

                rootDescription:CreateTitle(L["Purge"])
                rootDescription:CreateButton(L["Purge deleted pastes"], function()
                    StaticPopupDialogs["PASTENG_CONFIRM_PURGE"].text = string.format(L["Do you want to permanently delete all %d deleted pastes? This cannot be undone."], #deletedPastes)
                    StaticPopup_Show("PASTENG_CONFIRM_PURGE")
                end)
            end
        end)
    end

    local function HasPasteChanged()
        if not DialogModule.CurrentPasteName then
            return true
        end

        if DialogModule.CurrentPasteIsDeleted then
            return DialogModule.TextBox:GetText() ~= DBModule:LoadDeletedPaste(DialogModule.CurrentPasteName)
        end

        return DialogModule.TextBox:GetText() ~= DBModule:LoadPaste(DialogModule.CurrentPasteName)
    end

    local function SaveButton_OnClick()
        if DialogModule.CurrentPasteName then
            if not HasPasteChanged() then
                return
            end

            StaticPopup_Show("PASTENG_WARN_OVERWRITE", nil, nil, { DialogModule.CurrentPasteName, DialogModule.TextBox:GetText() })
        else
            StaticPopup_Show("PASTENG_SAVE", nil, nil, DialogModule.TextBox:GetText())
        end
    end

    local function SaveAsButton_OnClick()
        StaticPopup_Show("PASTENG_SAVE", nil, nil, DialogModule.TextBox:GetText())
    end

    local function DeleteButton_OnClick()
        if DialogModule.CurrentPasteIsDeleted then
            local newName = DBModule:UndeletePaste(DialogModule.CurrentPasteName)

            if not newName then
                return
            end

            DialogModule:SetCurrentPaste(newName, false)
            DialogModule:UpdateTitle()
            DialogModule:UpdateFooter()
            DialogModule:RefreshLoadDeleteButtons()
            DialogModule:RefreshExportButton()
            return
        end

        MenuUtil.CreateContextMenu(UIParent, function(_, rootDescription)
            rootDescription:CreateTitle(L["Select paste to delete"])

            EnableMenuScrolling(rootDescription)

            for _, savedPaste in ipairs(DBModule:ListSavedPastes()) do
                rootDescription:CreateButton(savedPaste, function()
                    StaticPopupDialogs["PASTENG_CONFIRM_DELETE"].text = string.format(L["Do you want to delete the %s paste?"], savedPaste)
                    StaticPopup_Show("PASTENG_CONFIRM_DELETE", nil, nil, savedPaste)
                end)
            end
        end)
    end

    function DialogModule:DoClear()
        DialogModule.TextBox:SetText("")
        DialogModule:SetCurrentPaste(nil, false)
        DialogModule:UpdateFooter()
        DialogModule:UpdateTitle()
        DialogModule:RefreshLoadDeleteButtons()
        DialogModule:RefreshPasteCloseButtons()
        DialogModule:RefreshShareButton()
    end

    local function ClearButton_OnClick()
        DialogModule:DoClear()
        DialogModule.TextBox:SetFocus()
    end

    local function ShareButton_OnClick()
        local function SharePaste(target)
            if addonPresence[target] then
                local serializedMessage = AceSerializer:Serialize(DialogModule.TextBox:GetText())
                DialogModule:SendCommMessage(messagePrefixes.PASTENG_SHARE, serializedMessage, "WHISPER", target)
            else
                InternalSendChatMessageWrapper(L["Please install or update the PasteNG addon to receive shared pastes."], "WHISPER", target)
                PasteNG:Print(string.format(L["Player %s does not have PasteNG. Whisper sent."], target))
            end
        end

        MenuUtil.CreateContextMenu(UIParent, function(_, rootDescription)
            rootDescription:CreateTitle(L["Select target to send to"])

            EnableMenuScrolling(rootDescription)

            for _, partyMember in ipairs(GetPartyMembers()) do
                rootDescription:CreateButton(partyMember, function()
                    SharePaste(partyMember)
                end)
            end
        end)
    end

    local function ExportButton_OnClick()
        DialogModule:ShowExportDialog()
    end

    local function ImportButton_OnClick()
        DialogModule:ShowImportDialog()
    end

    function DialogModule:ShowExportDialog()
        local exportData = DBModule:ExportAllPastes()

        if not exportData or exportData == "" then
            PasteNG:Print(L["No pastes to export"])
            return
        end

        if not DialogModule.ExportFrame then
            local frame = AceGUI:Create("Frame")

            local minimumFrameWidth = 600
            local minimumFrameHeight = 450

            frame:SetWidth(minimumFrameWidth)
            frame:SetHeight(minimumFrameHeight)
            frame:SetLayout("Fill")
            frame:SetTitle(L["Export Saved Pastes"])

            -- Prevent the window from being dragged off screen
            frame.frame:SetClampedToScreen(true)

            -- Set frame strata
            frame.frame:SetFrameStrata("DIALOG")

            -- Make it fixed size
            frame:EnableResize(false)

            -- Create the main content group
            local contentGroup = AceGUI:Create("SimpleGroup")
            contentGroup:SetLayout("Flow")
            contentGroup:SetFullWidth(true)
            contentGroup:SetFullHeight(true)

            -- Create text box container
            local textBoxContainer = AceGUI:Create("SimpleGroup")
            textBoxContainer:SetLayout("Fill")
            textBoxContainer:SetFullWidth(true)
            textBoxContainer:SetFullHeight(true)

            -- Create text box for export data
            local textBox = AceGUI:Create("MultiLineEditBox")
            textBox:SetMaxLetters(0) -- Allow unlimited characters
            textBox:SetNumLines(15) -- Show more lines
            textBox:SetFullWidth(true)
            textBox:SetFullHeight(true)
            textBox:DisableButton(true) -- Remove OK button
            textBox:SetLabel(L["Copy the export data below and save it to a file:"])
            textBoxContainer:AddChild(textBox)

            contentGroup:AddChild(textBoxContainer)

            frame:AddChild(contentGroup)

            -- Store textbox reference on frame for easy access
            frame.ExportTextBox = textBox

            -- Close with escape key
            local globalFrameName = "PasteNGExportFrame"
            _G[globalFrameName] = frame.frame
            tinsert(UISpecialFrames, globalFrameName)

            DialogModule.ExportFrame = frame
        end

        -- Set the export data using the stored textbox reference
        DialogModule.ExportFrame.ExportTextBox:SetText(exportData)

        -- Show the dialog
        DialogModule.ExportFrame:Show()

        -- Auto-select the text for easy copying
        C_Timer.After(0.1, function()
            if DialogModule.ExportFrame and DialogModule.ExportFrame.ExportTextBox then
                DialogModule.ExportFrame.ExportTextBox:HighlightText()
                DialogModule.ExportFrame.ExportTextBox:SetFocus()
            end
        end)
    end

    function DialogModule:ShowImportDialog()
        StaticPopup_Show("PASTENG_IMPORT")
    end

    local function PasteCloseButton_OnClick()
        DialogModule.PasteDialog:Hide()
        DialogModule:SendPaste()
    end

    local function PasteButton_OnClick()
        DialogModule:SendPaste()
    end

    local function TextBox_OnTextChanged()
        -- Only refresh what depends on the text. The Load, Delete and Export buttons depend on
        -- saved data and the loaded paste, which don't change while typing.
        DialogModule:UpdateFooter()
        DialogModule:RefreshPasteCloseButtons()
        DialogModule:RefreshShareButton()
    end

    local function TextBox_OnEnterPressed()
        local shiftEnterSend = DBModule:GetValue("shift_enter_send")

        -- We need to make sure the paste buttons are enabled as well.
        -- Otherwise, we might try and paste when it is not possible.
        if shiftEnterSend and IsShiftKeyDown() and isPastedAllowed then
            DialogModule:SendPaste()
            DialogModule.PasteDialog:Hide()
        else
            DialogModule.TextBox.editBox:Insert("\n")
        end
    end

    local function TargetDropdown_OnValueChanged(key, targetNameTextBox)
        DBModule:SetValue("selected_target", key)

        if key == CHAT_TYPE_WHISPER or key == CHAT_TYPE_BN_WHISPER then
            targetNameTextBox:SetDisabled(false)
            targetNameTextBox:SetFocus()
        else
            targetNameTextBox:SetDisabled(true)
        end

        -- The paste buttons depend on the selected target, so always refresh them.
        DialogModule:RefreshPasteCloseButtons()
    end

    local function TargetNameTextBox_OnEnterPressed(self)
        self:ClearFocus()
    end

    local function TargetNameTextBox_OnTextChanged()
        DBModule:SetValue("selected_whisper_target", DialogModule.TargetNameTextBox:GetText())

        DialogModule:RefreshPasteCloseButtons()
    end

    function DialogModule:CreateDialog()
        local rightButtonsWidth = 100
        local bottomButtonWidth = 176
        local textBoxRightMargin = rightButtonsWidth + 50
        local textBoxBottomMargin = 145

        local function CreateMainFrame()
            local mainFrame = AceGUI:Create("Frame")

            local minimumFrameWidth = 500
            local minimumFrameHeight = 400

            -- Create the window and set the title.
            mainFrame:SetTitle(string.format("%s %s", PasteNG.Name, PasteNG.Version))

            -- Prevent the window from being dragged off screen.
            mainFrame.frame:SetClampedToScreen(true)

            -- "Downgrade" the Frame Strata to "DIALOG" to avoid it being on top of dropdown menues.
            mainFrame.frame:SetFrameStrata("DIALOG")

            -- Persist the window position in the config, so it is remembered between sessions.
            mainFrame:SetStatusTable(DBModule.AceDB.profile.mainFramePosition)

            -- Set window size if width and height isn't stored, we default to the minimums.
            if not DBModule.AceDB.profile.mainFramePosition.width or not DBModule.AceDB.profile.mainFramePosition.height then
                mainFrame:SetWidth(minimumFrameWidth)
                mainFrame:SetHeight(minimumFrameHeight)
            end

            mainFrame.frame:SetResizeBounds(minimumFrameWidth, minimumFrameHeight)

            -- Store the frame on the module.
            DialogModule.PasteDialog = mainFrame

            return mainFrame
        end

        local function CreateButton(parentFrame, anchor, text, width, height, point, xOffset, yOffset)
            local button = CreateFrame("Button", nil, parentFrame, "UIPanelButtonTemplate")
            button:SetPoint(point, anchor, xOffset, yOffset)
            button:SetHeight(height)
            button:SetWidth(width)
            button:SetText(text)
            return button
        end

        local function CreateTextBox(mainFrame)
            local textBoxContainer = AceGUI:Create("SimpleGroup")
            textBoxContainer:SetLayout("Fill")

            -- Dummy values, since the resize hook will make sure it has the correct size as soon as the window loads.
            textBoxContainer:SetWidth(100)
            textBoxContainer:SetHeight(100)

            local textBox = AceGUI:Create("MultiLineEditBox")
            textBox:SetMaxLetters(0)    -- Allow unlimited number of characters in the textbox.
            textBox:SetNumLines(10)     -- Show 10 lines of text.
            textBox:DisableButton(true) -- Remove the Okay button.
            textBox:SetText("")         -- Clear any text that might be in the textbox

            -- Enable full width and height, so we follow the container, which follows the window size.
            textBox:SetFullHeight(true)
            textBox:SetFullWidth(true)

            -- Set the textbox header label to the correct value.
            textBox:SetLabel(GetTextBoxHeader())

            textBoxContainer:AddChild(textBox)
            mainFrame:AddChild(textBoxContainer)

            return textBox, textBoxContainer
        end

        local function CreateTargetDropdown(mainFrame)
            local targetGroup = AceGUI:Create("SimpleGroup")
            targetGroup:SetLayout("Flow")
            targetGroup:SetFullWidth(true)

            local targetDropdown = AceGUI:Create("Dropdown")
            targetDropdown:SetMultiselect(false)
            targetDropdown:SetLabel(L["Paste to:"])
            targetDropdown:SetWidth(bottomButtonWidth - 5)
            RefreshTargetDropdown(targetDropdown)

            local targetNameTextBox = AceGUI:Create("EditBox")
            targetNameTextBox:SetMaxLetters(30)
            targetNameTextBox:SetWidth(bottomButtonWidth)
            targetNameTextBox:DisableButton(true)
            targetNameTextBox:SetText(DBModule:GetValue("selected_whisper_target") or "")

            local previousSelectedTarget = DBModule:GetValue("selected_target")
            targetNameTextBox:SetDisabled(previousSelectedTarget ~= CHAT_TYPE_WHISPER and previousSelectedTarget ~= CHAT_TYPE_BN_WHISPER)

            targetGroup:AddChild(targetDropdown)
            targetGroup:AddChild(targetNameTextBox)

            mainFrame:AddChild(targetGroup)

            return targetDropdown, targetNameTextBox
        end

        -- Define all controls
        local mainFrame = CreateMainFrame()
        local loadButton = CreateButton(mainFrame.frame, mainFrame.frame, L["Load"], rightButtonsWidth, 24, "TOPRIGHT", -27, -27)
        local saveButton = CreateButton(mainFrame.frame, loadButton, L["Save"], rightButtonsWidth, 24, "TOPRIGHT", 0, -24)
        local saveAsButton = CreateButton(mainFrame.frame, saveButton, L["Save As"], rightButtonsWidth, 24, "TOPRIGHT", 0, -24)
        local deleteButton = CreateButton(mainFrame.frame, saveAsButton, L["Delete"], rightButtonsWidth, 24, "TOPRIGHT", 0, -24)
        local clearButton = CreateButton(mainFrame.frame, deleteButton, L["Clear"], rightButtonsWidth, 24, "TOPRIGHT", 0, -24)
        local shareButton = CreateButton(mainFrame.frame, clearButton, L["Share"], rightButtonsWidth, 24, "TOPRIGHT", 0, -24)
        local exportButton = CreateButton(mainFrame.frame, shareButton, L["Export"], rightButtonsWidth, 24, "TOPRIGHT", 0, -24)
        local importButton = CreateButton(mainFrame.frame, exportButton, L["Import"], rightButtonsWidth, 24, "TOPRIGHT", 0, -24)
        local pasteButton = CreateButton(mainFrame.frame, mainFrame.frame, L["Paste"], bottomButtonWidth, 24, "BOTTOMLEFT", 15, 45)
        local pasteCloseButton = CreateButton(mainFrame.frame, pasteButton, L["Paste and Close"], bottomButtonWidth, 24, "BOTTOMLEFT", bottomButtonWidth, 0)
        local textBox, textBoxContainer = CreateTextBox(mainFrame)
        local targetDropdown, targetNameTextBox = CreateTargetDropdown(mainFrame)

        -- Store controls on the module
        DialogModule.LoadButton = loadButton
        DialogModule.SaveButton = saveButton
        DialogModule.SaveAsButton = saveAsButton
        DialogModule.DeleteButton = deleteButton
        DialogModule.ClearButton = clearButton
        DialogModule.ShareButton = shareButton
        DialogModule.ExportButton = exportButton
        DialogModule.ImportButton = importButton
        DialogModule.PasteButton = pasteButton
        DialogModule.PasteCloseButton = pasteCloseButton
        DialogModule.TextBox = textBox
        DialogModule.TextBoxContainer = textBoxContainer
        DialogModule.TargetDropdown = targetDropdown
        DialogModule.TargetNameTextBox = targetNameTextBox

        -- Attach event handlers
        loadButton:SetScript("OnClick", LoadButton_OnClick)
        saveButton:SetScript("OnClick", SaveButton_OnClick)
        saveAsButton:SetScript("OnClick", SaveAsButton_OnClick)
        deleteButton:SetScript("OnClick", DeleteButton_OnClick)
        clearButton:SetScript("OnClick", ClearButton_OnClick)
        shareButton:SetScript("OnClick", ShareButton_OnClick)
        exportButton:SetScript("OnClick", ExportButton_OnClick)
        importButton:SetScript("OnClick", ImportButton_OnClick)
        pasteButton:SetScript("OnClick", PasteButton_OnClick)
        pasteCloseButton:SetScript("OnClick", PasteCloseButton_OnClick)
        textBox:SetCallback("OnTextChanged", function() TextBox_OnTextChanged() end)
        textBox.editBox:SetScript("OnEnterPressed", TextBox_OnEnterPressed)
        targetDropdown:SetCallback("OnEnter", function(self) RefreshTargetDropdown(self) end)
        targetDropdown:SetCallback("OnValueChanged", function(_, _, key) TargetDropdown_OnValueChanged(key, targetNameTextBox) end)
        targetNameTextBox:SetCallback("OnTextChanged", function() TargetNameTextBox_OnTextChanged() end )
        targetNameTextBox:SetCallback("OnEnterPressed", function(self) TargetNameTextBox_OnEnterPressed(self) end)

        -- Hook window vertical resizing
        hooksecurefunc(mainFrame, "OnHeightSet", function(_, newHeight)
            DialogModule.TextBoxContainer:SetHeight(newHeight - textBoxBottomMargin)
        end)

        -- Hook window horizontal resizing
        hooksecurefunc(mainFrame, "OnWidthSet", function(_, newWidth)
            DialogModule.TextBoxContainer:SetWidth(newWidth - textBoxRightMargin)
        end)

        -- Update the footer with the initial value.
        DialogModule:UpdateFooter()

        -- Refresh button status
        DialogModule:RefreshLoadDeleteButtons()
        DialogModule:RefreshExportButton()
        DialogModule:RefreshPasteCloseButtons()
        DialogModule:RefreshShareButton()

        -- Hook the escape key, so we can close the dialog with the escape key.
        local globalFrameName = "PasteNGDialogFrame"
        _G[globalFrameName] = mainFrame.frame
        tinsert(UISpecialFrames, globalFrameName)
    end

    function DialogModule:ShowDialog()
        if DialogModule.PasteDialog == nil then
            self:CreateDialog()
        end

        DBModule:PruneDeletedPastes()
        DialogModule:RefreshLoadDeleteButtons()

        DialogModule.PasteDialog:Show()
        DialogModule.TextBox:SetFocus()

        DialogModule:RefreshShareButton()
    end

    function DialogModule:ResetCoordinates()
        if DialogModule.PasteDialog then
            -- Close the dialog first, if it is open.
            DialogModule.PasteDialog:Hide()

            -- Release the frame.
            AceGUI:Release(DialogModule.PasteDialog)
        end

        -- Reset the saved data.
        DBModule.AceDB.profile.mainFramePosition = {}

        -- Clear the stored frame, to force recreation on next open.
        DialogModule.PasteDialog = nil

        -- Show message box.
        StaticPopup_Show("PASTENG_POSITION_RESET")
    end

    function DialogModule:PresenceReceived(_, message, _, sender)
        if not sender or sender == UnitName("player") or not message then
            return
        end

        if message > PasteNG.Version and not hasShownUpdateNotification then
            PasteNG:Print(L["Your PasteNG version is out of date! A newer version is available."])
            hasShownUpdateNotification = true
        end

        -- Only reply if we haven't seen this sender before
        if not addonPresence[sender] then
            DialogModule:SendCommMessage(messagePrefixes.PASTENG_PRESENCE, PasteNG.Version, "WHISPER", sender)
            addonPresence[sender] = true
        end
    end

    local rosterUpdatePending = false

    function DialogModule:OnGroupRosterUpdate()
        self:RefreshShareButton()

        -- GROUP_ROSTER_UPDATE fires in bursts, so coalesce them into a single announcement.
        if rosterUpdatePending then
            return
        end

        rosterUpdatePending = true

        C_Timer.After(1, function()
            rosterUpdatePending = false

            wipe(addonPresence)
            self:AnnouncePresence()
        end)
    end
end

function DialogModule:OnInitialize()
    if not C_AddOns.IsAddOnLoaded("Paste") then
        DialogModule:RegisterChatCommand("paste", "HandleChatCommand")
    else
        StaticPopup_Show("PASTENG_WARN_ABOUT_PASTE")
    end

    self:CreateDialog()

    DialogModule:RegisterChatCommand("pasteng", "HandleChatCommand")
end

function DialogModule:SharePasteReceived(_, message, _, sender)
    -- Check if the sender is in our group.
    if not IsInGroup() or not UnitInParty(sender) then
        return
    end

    local sharingEnabled = DBModule:GetValue("enable_sharing")

    if sharingEnabled == false then
        return
    end

    local success, deserializedMessage = AceSerializer:Deserialize(message)

    if success == false or type(deserializedMessage) ~= "string" or #deserializedMessage > 100000 then
        return
    end

    -- Ask the user if they want to accept the paste.
    StaticPopupDialogs["PASTENG_SHARE_CONFIRM"].text = string.format(L["%s wants to share a paste with you. Do you want to accept it?"], sender)
    StaticPopup_Show("PASTENG_SHARE_CONFIRM", nil, nil, deserializedMessage)
end

function DialogModule:OnEnable()
    -- Register the event for when the player changes their group status.
    self:RegisterEvent("GROUP_ROSTER_UPDATE", "OnGroupRosterUpdate")

    -- Register communication messages
    self:RegisterComm(messagePrefixes.PASTENG_SHARE, "SharePasteReceived")
    self:RegisterComm(messagePrefixes.PASTENG_PRESENCE, "PresenceReceived")

    -- Announce our presence on when addon is loaded
    C_Timer.After(2, function() self:AnnouncePresence() end)
end

local function PrintUsage()
    PasteNG:Print(L["PasteNG Usage:"])
    PasteNG:Print(L["/pasteng show - Show the pasteng dialog"])
    PasteNG:Print(L["/pasteng config - Open the configuration"])
    PasteNG:Print(L["/pasteng minimap - Toggle the minimap icon"])
    PasteNG:Print(L["/pasteng import - Open the import dialog"])
    PasteNG:Print(L["/pasteng export - Open the export dialog"])
    PasteNG:Print(L["/pasteng send Saved Paste name - Send a save paste to the default channel"])
    PasteNG:Print(L["/pasteng send Saved Paste name channel - Send a save paste to a specific channel"])
end

local function SplitString(input)
    local spat, epat = [=[^(['"])]=], [=[(['"])$]=]
    local buf, quoted
    local result = {}

    for str in input:gmatch("%S+") do
      local squoted = str:match(spat)
      local equoted = str:match(epat)
      local escaped = str:match([=[(\*)['"]$]=])
      if squoted and not quoted and not equoted then
        buf, quoted = str, squoted
      elseif buf and equoted == quoted and #escaped % 2 == 0 then
        str, buf, quoted = buf .. ' ' .. str, nil, nil
      elseif buf then
        buf = buf .. ' ' .. str
      end

      if not buf then
        tinsert(result, (str:gsub(spat,""):gsub(epat,"")))
      end
    end

    return result
end

function DialogModule:HandleChatCommand(message)
    local parameters = SplitString(message)

    local method = parameters[1]

    if method == "show" then
        self:ShowDialog()
    elseif method == "config" then
        Settings.OpenToCategory(ConfigModule.CategoryId)
    elseif method == "minimap" then
        MinimapModule:ToggleMinimapIcon()
    elseif method == "import" then
        self:ShowImportDialog()
    elseif method == "export" then
        if not DBModule:AnySavedPastes() then
            PasteNG:Print(L["No pastes to export"])
            return
        end
        self:ShowExportDialog()
    elseif method == "send" then
        if #parameters < 2 or #parameters > 3 then
            PrintUsage()
            return
        end

        local text = DBModule:LoadPaste(parameters[2])
        local channel = parameters[3] and strupper(parameters[3]) or CHAT_TYPE_SAY

        if not text then
            PasteNG:Print(L["Saved paste not found"])
            return
        end

        if channel == CHAT_TYPE_BN_WHISPER or channel == CHAT_TYPE_WHISPER then
            PasteNG:Print(L["You cannot send using whisper this way - please use the dialog instead"])
            return
        end

        self:SendPaste(text, channel)
    else
        PrintUsage()
    end
end

-- Shared handlers for the popups that have an edit box and require some text before Accept is enabled.
local function PopupEditBoxOnEnterPressed(self)
    _G[self:GetParent():GetName() .. "Button1"]:Click()
end

local function PopupEditBoxOnTextChanged(self)
    local button = _G[self:GetParent():GetName() .. "Button1"]

    if #self:GetText() > 0 then
        button:Enable()
    else
        button:Disable()
    end
end

StaticPopupDialogs["PASTENG_CONFIRM_DELETE"] = {
    text = "",
    button1 = "Yes",
    button2 = "No",
    OnAccept = function(self, data)
        DBModule:SoftDeletePaste(data)

        DialogModule:RefreshLoadDeleteButtons()
        DialogModule:RefreshExportButton()

        if DialogModule.CurrentPasteName == data then
            DialogModule:DoClear()
        end
    end,
    enterClicksFirstButton = true,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
}

StaticPopupDialogs["PASTENG_CONFIRM_PURGE"] = {
    text = "",
    button1 = "Yes",
    button2 = "No",
    OnAccept = function(self, data)
        DBModule:PurgeAllDeletedPastes()

        if DialogModule.CurrentPasteIsDeleted then
            DialogModule:DoClear()
        end

        DialogModule:RefreshLoadDeleteButtons()
    end,
    enterClicksFirstButton = true,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
}

StaticPopupDialogs["PASTENG_SAVE"] = {
    text = L["Please enter the name of your paste:"],
    button1 = ACCEPT,
    button2 = CANCEL,
    hasEditBox = true,
    OnAccept = function(self, data)
        local pasteName

        if self.EditBox then
            pasteName = self.EditBox:GetText()
        else
            pasteName = self.editBox:GetText()
        end

        -- Ignore empty or whitespace-only names, and trim the rest.
        pasteName = strtrim(pasteName or "")

        if pasteName == "" then
            return
        end

        if DBModule:DoesPasteExist(pasteName) then
            StaticPopup_Hide("PASTENG_SAVE")
            StaticPopup_Show("PASTENG_WARN_OVERWRITE", nil, nil, { pasteName, data })
        else
            DoPasteSave(pasteName, data)
        end
    end,
    EditBoxOnEnterPressed = PopupEditBoxOnEnterPressed,
    EditBoxOnTextChanged = PopupEditBoxOnTextChanged,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
}

StaticPopupDialogs["PASTENG_WARN_OVERWRITE"] = {
    text = L["This will overwrite an existing saved paste, are you sure?"],
    button1 = ACCEPT,
    button2 = CANCEL,
    OnAccept = function(self, data)
        DoPasteSave(data[1], data[2])
    end,
    enterClicksFirstButton = true,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
}

StaticPopupDialogs["PASTENG_WARN_ABOUT_PASTE"] = {
    text = L["PasteNG isn't compatible with the Paste addon (including the old PasteNG version). Please uninstall or delete the Paste addon folder."],
    button1 = "OK",
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
}

StaticPopupDialogs["PASTENG_BATTLE_NET_FRIEND_NOT_FOUND"] = {
    text = L["Battle.net friend not found."],
    button1 = "OK",
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
}

StaticPopupDialogs["PASTENG_POSITION_RESET"] = {
    text = L["Window size and position has been reset."],
    button1 = "OK",
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
}

StaticPopupDialogs["PASTENG_SHARE_CONFIRM"] = {
    text = "",
    button1 = ACCEPT,
    button2 = CANCEL,
    OnAccept = function(self, data)
        -- Show the dialog and set the text box to the received paste.
        DialogModule:ShowDialog()
        DialogModule:SetCurrentPaste(nil, false)
        DialogModule.TextBox:SetText(data)
        DialogModule:UpdateFooter()

        DialogModule:RefreshPasteCloseButtons()
        DialogModule:RefreshShareButton()
    end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
}

StaticPopupDialogs["PASTENG_IMPORT"] = {
    text = L["Paste the export data below to import pastes:"],
    button1 = L["Import"],
    button2 = CANCEL,
    hasEditBox = true,
    editBoxWidth = 350,
    OnAccept = function(self)
        local importData

        if self.EditBox then
            importData = self.EditBox:GetText()
        else
            importData = self.editBox:GetText()
        end

        if not importData or importData:match("^%s*$") then
            PasteNG:Print(L["Please enter import data"])
            return
        end

        local success, result = DBModule:ImportAllPastes(importData:match("^%s*(.-)%s*$") or importData)

        if success then
            PasteNG:Print(string.format(L["Successfully imported %d pastes"], result))

            -- Refresh the main dialog buttons if it's open
            if DialogModule.PasteDialog and DialogModule.PasteDialog:IsShown() then
                DialogModule:RefreshLoadDeleteButtons()
                DialogModule:RefreshExportButton()
            end
        else
            PasteNG:Print(L["Failed to import pastes:"] .. " " .. (result or L["Unknown error"]))
        end
    end,
    EditBoxOnEnterPressed = PopupEditBoxOnEnterPressed,
    EditBoxOnTextChanged = PopupEditBoxOnTextChanged,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
}
