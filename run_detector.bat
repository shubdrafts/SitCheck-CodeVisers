@echo off
setlocal
cd /d "%~dp0"

:: ---------------------------------------------------------------------
::  SitCheck live occupancy detector
::
::  Start the backend FIRST (start_services.bat does both):
::      cd backend-springboot && java -jar target\occupancy-service.jar
::
::  MODE 1 - TRAINED MODEL (default). A model trained on THIS venue.
::  MODE 2 - ZONES. Set ZONES to a zones.json from zone_editor.py; uses
::           stock yolo11n.pt with no training at all.
::
::  Class names are read out of the .pt file and matched BY NAME, so
::  classes.txt / data.yaml disagreeing does not matter. Pass --probe to
::  print the mapping and exit without running detection.
:: ---------------------------------------------------------------------

:: --- edit these ------------------------------------------------------
::  New Hotel Samruddhi model + footage. Drop them at these paths:
::      YOLO\samruddhi_model\best.pt      <- the newly trained weights
::      YOLO\media\Demo.mp4               <- the demo footage
set "MODEL=YOLO\samruddhi_model\best.pt"
set "SOURCE=YOLO\media\Demo.mp4"
set "TABLES=5"
set "ZONES="
::  --override-bookings: while the demo video plays its values win over
::  bookings. They come back when it stops. Leave it out for a real camera.
set "EXTRA=--loop --show --interval 2.0 --override-bookings"

::  Hotel Samruddhi's restaurants.id. Publishing under the real UUID is what
::  makes the backend mirror each reading onto the restaurant row, so the
::  diner list, map markers, owner dashboard and the availability donut all
::  follow the camera.
set "RESTAURANT=e421279f-e321-4077-b603-9726798e7cc4"

::  For the real camera, swap SOURCE for the stream and drop --loop:
::      set "SOURCE=rtsp://user:pass@192.168.1.50:554/stream1"
::      set "EXTRA=--show"
:: ---------------------------------------------------------------------

::  Fall back to the original 3-table model/video if the new ones are not in
::  place yet, so the demo still runs rather than erroring out.
if not exist "%MODEL%" (
  echo [!] %MODEL% not found - falling back to the original model.
  set "MODEL=YOLO\my_model\train\weights\best.pt"
  set "TABLES=3"
)
if not exist "%SOURCE%" (
  echo [!] %SOURCE% not found - falling back to Test.mp4.
  set "SOURCE=YOLO\my_model\Test.mp4"
)

::  The backend's first database call can take ~30s, which made the first
::  readings time out. Wait for that here, before the video starts.
echo Waiting for the backend...
curl -s -o nul --max-time 60 --retry 30 --retry-delay 1 --retry-connrefused "http://localhost:3000/api/occupancy?restaurantId=%RESTAURANT%"

if not "%ZONES%"=="" goto zonemode

if not exist "%MODEL%" goto nomodel
echo Mode: trained model  (%MODEL%)
echo Source: %SOURCE%   Tables: %TABLES%
".venv\Scripts\python.exe" "YOLO\detection\sitcheck_detector.py" ^
  --model "%MODEL%" --source "%SOURCE%" --restaurant-id "%RESTAURANT%" ^
  --total-tables %TABLES% %EXTRA% %*
goto reset

:zonemode
set "MODEL=New YOLO\yolo11n.pt"
if not exist "%MODEL%" goto nomodel
if not exist "%ZONES%" (
  echo [X] Zone file not found: %ZONES%
  echo     Draw it first with YOLO\detection\zone_editor.py
  goto done
)
echo Mode: zones  (%ZONES%, stock COCO model - no training)
".venv\Scripts\python.exe" "YOLO\detection\sitcheck_detector.py" ^
  --model "%MODEL%" --source "%SOURCE%" --zones "%ZONES%" ^
  --restaurant-id "%RESTAURANT%" %EXTRA% %*
goto reset

:reset
::  Demo over: put the tables back to how they were before the video.
call "%~dp0reset_demo.bat" /nopause
goto done

:nomodel
echo [X] Model not found: %MODEL%

:done
pause
