#!/bin/zsh
# Build: ./build.sh (Debug) oppure CONFIG=Release ./build.sh. Con "test" esegue i test.
cd "${0:A:h}" && source Tools/env.sh
xcodebuild -project Coordinator.xcodeproj -scheme Coordinator -configuration ${CONFIG:-Debug} \
  -derivedDataPath "${DERIVED:-build.noindex/DerivedData}" -destination "platform=macOS,arch=arm64" \
  -allowProvisioningUpdates "${SIGNING[@]}" ${ONLY:+-only-testing:CoordinatorTests/${ONLY/#%1/ShowcaseTests}} ${1:-build} 2>&1
