#!/bin/sh
set -eu
model="$SRCROOT/VintageCam/LocalModels/LaMa.mlpackage"
if [ ! -d "$model" ]; then
    echo "warning: LaMa absent. Run python3 tools/fetch_lama.py to enable object removal."
    exit 0
fi
compiled="$DERIVED_FILE_DIR/LaMa.mlmodelc"
if [ ! -d "$compiled" ] || [ "$model/Data/com.apple.CoreML/weights/weight.bin" -nt "$compiled" ] || [ "$model/Data/com.apple.CoreML/model.mlmodel" -nt "$compiled" ]; then
    rm -rf "$compiled"
    xcrun coremlcompiler compile "$model" "$DERIVED_FILE_DIR" --platform iOS --deployment-target 17.0
fi
destination="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/LaMa.mlmodelc"
mkdir -p "$(dirname "$destination")"
rm -rf "$destination"
ditto "$compiled" "$destination"
cp "$SRCROOT/THIRD_PARTY_LICENSES/LaMa-APACHE-2.0.txt" "$(dirname "$destination")/LaMa-APACHE-2.0.txt"
cp "$SRCROOT/THIRD_PARTY_LICENSES/LaMa-NOTICE.txt" "$(dirname "$destination")/LaMa-NOTICE.txt"
