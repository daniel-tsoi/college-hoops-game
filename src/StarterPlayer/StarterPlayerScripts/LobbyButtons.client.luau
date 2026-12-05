-- Larger lobby controls share one responsive layout; Daily remains compact.
local playerGui=game:GetService("Players").LocalPlayer:WaitForChild("PlayerGui")
local rows={Shop={0,0},Quests={1,0},Collection={0,1},GoldCards={1,1},BestTeam={0,2},Leaderboard={1,2},IllegalHoops={1,-1}}
local tracked=setmetatable({},{__mode="k"})
-- The lobby cash label rides above the top-left button. It used to be pinned at
-- a fixed offset in ShopUI while the buttons moved with the viewport, so the two
-- collided between roughly half and full scale -- half-screen and tablet sizes.
local function attach(button)
 local isCash=button:IsA("TextLabel") and button.Name=="Cash"
 if not (button:IsA("TextButton") or isCash) or not button.Parent:IsA("ScreenGui") or tracked[button] then return end
 local row=rows[button.Name]
 if not row and not isCash and button.Name~="Build" and button.Name~="Settings" and button.Name~="Tutorial" then return end
 tracked[button]=true
 local updating=false
 local function fit()
  if updating or not button.Parent then return end
  updating=true
  local camera=workspace.CurrentCamera
  local viewport=camera and camera.ViewportSize or Vector2.new(1280,720)
  -- One scale from the viewport's shortest side against a 1280x720 reference.
  -- Sizing each control off the width alone kept them at half the screen no
  -- matter how small it got, which is why they looked oversized on a
  -- half-screen window, a phone or a tablet. Everything shrinks together now.
  local scale=math.clamp(math.min(viewport.X/1280,viewport.Y/720),.5,1)
  local pad=math.round(20*scale)
  -- Shared with the cash label so it cannot drift out of step with the grid.
  local width=math.max(72,math.min(math.round(276*scale),(viewport.X-3*pad)/2))
  -- Floor first, so a very short viewport cannot invert the clamp.
  local tallest=math.max(34,(viewport.Y-math.round(190*scale))/4)
  local height=math.clamp(math.round(78*scale),34,tallest)
  local gap=math.round(10*scale)
  -- Top edge of the top row, measured up from the bottom of the screen.
  local topRow=math.round(120*scale)+3*(height+gap)
  if isCash then
   local cashHeight=math.round(36*scale)
   button.Size=UDim2.fromOffset(width,cashHeight)
   -- Sits one gap clear of the top row, so it tracks the buttons at every size.
   button.Position=UDim2.new(0,pad,1,-(topRow+gap+cashHeight))
   button.TextSize=math.max(13,math.round(27*scale))
  elseif row then
   button.Size=UDim2.fromOffset(width,height)
   button.Position=UDim2.new(row[1],row[1]==0 and pad or -width-pad,1,-math.round(120*scale)-(3-row[2])*(height+gap))
   button.TextScaled=true
   local textLimit=button:FindFirstChildOfClass("UITextSizeConstraint")
   if textLimit then textLimit.MaxTextSize=math.max(12,math.round(24*scale)) end
  elseif button.Name=="Build" then
   local height=math.round(96*scale)
   button.Size=UDim2.new(1,-2*pad,0,height);button.TextSize=math.max(15,math.round(30*scale))
   local limit=button:FindFirstChildOfClass("UISizeConstraint")
   if limit then limit.MaxSize=Vector2.new(math.round(480*scale),height) end
  elseif button.Name=="Tutorial" then
   button.Size=UDim2.fromOffset(math.round(150*scale),math.round(44*scale))
   button.Position=UDim2.fromOffset(pad,pad)
   button.TextSize=math.round(18*scale)
  else
   button.Position=UDim2.fromOffset(pad,pad+math.round(54*scale))
   local size=math.round(81*scale)
   button.Size=UDim2.fromOffset(size,size);button.TextSize=math.max(18,math.round(46*scale))
  end
  updating=false
 end
 if row then
  -- Solid team-coloured faces instead of dark boxes with thin outlines: the face
  -- is the button's own accent (its border colour) darkened, so each keeps its
  -- identity -- gold Shop, red Quests, blue Collection, orange Illegal Hoops.
  local function face()
   local stroke=button:FindFirstChildOfClass("UIStroke")
   if not stroke then return end
   button.BackgroundColor3=stroke.Color:Lerp(Color3.fromRGB(12,12,16),.5)
   stroke.Thickness=3
  end
  local function watch(child)
   if child:IsA("UIStroke") then child:GetPropertyChangedSignal("Color"):Connect(face);face() end
  end
  button.ChildAdded:Connect(watch)
  for _,child in ipairs(button:GetChildren()) do watch(child) end
  if not button:FindFirstChildOfClass("UICorner") then
   local round=Instance.new("UICorner");round.CornerRadius=UDim.new(0,10);round.Parent=button
  end
  button.Font=Enum.Font.GothamBlack
end
 if row then
  -- The floor sits below the smallest MaxTextSize fit() can set, so the
  -- constraint can never end up with a minimum above its maximum.
  local limit=Instance.new("UITextSizeConstraint");limit.MaxTextSize=24;limit.MinTextSize=10;limit.Parent=button
 end
 button:GetPropertyChangedSignal("Position"):Connect(fit)
 button:GetPropertyChangedSignal("Size"):Connect(fit)
 local function bindCamera()
  local camera=workspace.CurrentCamera
  if camera then camera:GetPropertyChangedSignal("ViewportSize"):Connect(fit) end
  fit()
 end
 workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(bindCamera)
 bindCamera()
end
playerGui.DescendantAdded:Connect(attach)
for _,object in ipairs(playerGui:GetDescendants()) do attach(object) end
