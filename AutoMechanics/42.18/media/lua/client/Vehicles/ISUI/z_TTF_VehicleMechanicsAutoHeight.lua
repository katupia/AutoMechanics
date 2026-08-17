require "Vehicles/ISUI/ISVehicleMechanics"

if ISVehicleMechanics and not ISVehicleMechanics.TTF_AutoHeightPatchApplied then
    ISVehicleMechanics.TTF_AutoHeightPatchApplied = true

    local SCREEN_MARGIN = 12
    local BOTTOM_PADDING = 10
    local EXTRA_LIST_PADDING = 14 -- Extra room for custom fonts / category spacing
    local SCROLLBAR_EPSILON = 2

    local function getListContentHeight(list)
        if not list or not list.items then return 0 end

        local height = 0
        local baseHeight = list.itemheight or 0

        for _, item in ipairs(list.items) do
            local rowHeight = item.height or baseHeight

            -- Vehicle categories draw 5 px taller than normal rows in vanilla doDrawItem().
            -- Before the first prerender, item.height does not know this yet.
            if item.item and item.item.cat and rowHeight <= baseHeight then
                rowHeight = rowHeight + 5
            end

            height = height + rowHeight
        end

        return height
    end

    local function resetListScrollHeight(list)
        if not list or not list.javaObject then return end

        list:setScrollHeight(0)
        list:setYScroll(0)
        list.smoothScrollTargetY = nil
        list.smoothScrollY = nil
    end

    local function syncListScrollState(list, contentHeight)
        if not list or not list.javaObject then return end

        contentHeight = contentHeight or getListContentHeight(list)

        local visibleHeight = list:getHeight()
        local visibleWidth = list:getWidth()

        -- ISScrollBar does not always follow the resized listbox height correctly.
        -- If its own height stays smaller than the listbox, it can still render a fake scrollbar.
        if list.vscroll then
            list.vscroll:setX(visibleWidth - list.vscroll:getWidth())
            list.vscroll:setY(0)
            list.vscroll:setHeight(visibleHeight)
            list.vscroll.scrolling = false
            list.vscroll.pos = 0
        end

        local finalScrollHeight = contentHeight

        -- If the whole list fits, force scrollHeight to the visible list height.
        -- This removes the scrollbar render condition completely.
        if contentHeight <= visibleHeight + SCROLLBAR_EPSILON then
            finalScrollHeight = visibleHeight

            list:setYScroll(0)
            list.smoothScrollTargetY = nil
            list.smoothScrollY = nil

            if list.vscroll then
                list.vscroll.barx = 0
                list.vscroll.bary = 0
                list.vscroll.barwidth = 0
                list.vscroll.barheight = 0
            end
        end

        list:setScrollHeight(math.max(visibleHeight, finalScrollHeight))
    end

    local function installListPrerenderClamp(list)
        if not list or list.TTF_AutoHeightPrerenderClamp then return end
        list.TTF_AutoHeightPrerenderClamp = true

        local old_prerender = list.prerender

        list.prerender = function(self, ...)
            syncListScrollState(self)

            local result
            if old_prerender then
                result = old_prerender(self, ...)
            else
                result = ISScrollingListBox.prerender(self, ...)
            end

            syncListScrollState(self)

            return result
        end
    end

    local function updateResizeWidgets(ui)
        if not ui then return end

        local rh = ui:resizeWidgetHeight()

        if ui.resizeWidget then
            ui.resizeWidget:setX(ui:getWidth() - rh)
            ui.resizeWidget:setY(ui:getHeight() - rh)
        end

        if ui.resizeWidget2 then
            ui.resizeWidget2:setY(ui:getHeight() - rh)
            ui.resizeWidget2:setWidth(ui:getWidth() - rh)
        end
    end

    local function disableResizeWidgets(ui)
        if not ui then return end

        ui.resizable = false

        if ui.resizeWidget then
            if ui.removeChild then
                ui:removeChild(ui.resizeWidget)
            end
            ui.resizeWidget:setVisible(false)
            ui.resizeWidget:setEnabled(false)
            ui.resizeWidget = nil
        end

        if ui.resizeWidget2 then
            if ui.removeChild then
                ui:removeChild(ui.resizeWidget2)
            end
            ui.resizeWidget2:setVisible(false)
            ui.resizeWidget2:setEnabled(false)
            ui.resizeWidget2 = nil
        end
    end

    function ISVehicleMechanics:TTF_ResizeMechanicsListsToWindow()
        if not self.listbox or not self.bodyworklist then return end

        local rh = self.resizable and self:resizeWidgetHeight() or 0
        local listY = self.listbox:getY()
        local listHeight = self:getHeight() - rh - BOTTOM_PADDING - listY

        listHeight = math.max(0, listHeight)

        self.listbox:setHeight(listHeight)
        self.bodyworklist:setHeight(listHeight)

        syncListScrollState(self.listbox)
        syncListScrollState(self.bodyworklist)

        updateResizeWidgets(self)
    end

    function ISVehicleMechanics:TTF_AutoFitMechanicsLists()
        if not self.listbox or not self.bodyworklist then return end

        local rh = self.resizable and self:resizeWidgetHeight() or 0
        local listY = self.listbox:getY()

        local wantedListHeight = math.max(
            getListContentHeight(self.listbox),
            getListContentHeight(self.bodyworklist)
        ) + EXTRA_LIST_PADDING

        local wantedHeight = listY + wantedListHeight + rh + BOTTOM_PADDING
        wantedHeight = math.max(self.minimumHeight or 600, wantedHeight)

        local screenHeight = getCore():getScreenHeight()
        local maxHeight = math.max(self.minimumHeight or 600, screenHeight - SCREEN_MARGIN * 2)
        local finalHeight = math.min(wantedHeight, maxHeight)

        if self:getY() + finalHeight > screenHeight - SCREEN_MARGIN then
            self:setY(math.max(SCREEN_MARGIN, screenHeight - SCREEN_MARGIN - finalHeight))
        end

        self:setHeight(finalHeight)
        self:TTF_ResizeMechanicsListsToWindow()
    end

    local old_createChildren = ISVehicleMechanics.createChildren
    function ISVehicleMechanics:createChildren(...)
        old_createChildren(self, ...)

        installListPrerenderClamp(self.listbox)
        installListPrerenderClamp(self.bodyworklist)

        -- Vanilla shows resize widgets here, but the Vehicle Mechanics UI does not
        -- handle manual resizing safely. Auto-height replaces the need for resizing.
        disableResizeWidgets(self)

        self:TTF_AutoFitMechanicsLists()
    end

    local old_initParts = ISVehicleMechanics.initParts
    function ISVehicleMechanics:initParts(...)
        resetListScrollHeight(self.listbox)
        resetListScrollHeight(self.bodyworklist)

        old_initParts(self, ...)

        self:TTF_AutoFitMechanicsLists()
    end
end