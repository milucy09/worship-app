# Merge this definition into the existing post_install block in ios/Podfile.
# Keep flutter_additional_ios_build_settings(target).

target.build_configurations.each do |config|
  config.build_settings['GCC_PREPROCESSOR_DEFINITIONS'] ||= [
    '$(inherited)',
    'PERMISSION_MICROPHONE=1',
    'PERMISSION_CAMERA=1',
  ]
end
