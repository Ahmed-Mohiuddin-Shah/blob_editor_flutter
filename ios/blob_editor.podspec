#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html.
# Run `pod lib lint blob_editor.podspec` to validate before publishing.
#
Pod::Spec.new do |s|
  s.name             = 'blob_editor'
  s.version          = '0.2.0'
  s.summary          = 'Video frames for the blob_editor Flutter package.'
  s.description      = <<-DESC
Reads video size, length and single frames for the blob_editor Flutter package.
                       DESC
  s.homepage         = 'https://github.com/Ahmed-Mohiuddin-Shah/blob_editor_flutter'
  s.license          = { :file => '../LICENSE' }
  s.author           = 'Ahmed Mohiuddin Shah'
  s.source           = { :path => '.' }
  s.source_files = 'blob_editor/Sources/blob_editor/**/*'
  s.dependency 'Flutter'
  s.platform = :ios, '15.0'

  # Flutter.framework does not contain a i386 slice.
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
  s.swift_version = '5.0'

end
