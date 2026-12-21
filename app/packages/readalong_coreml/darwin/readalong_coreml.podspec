# Only for a CocoaPods build; the app builds with Swift Package Manager.
Pod::Spec.new do |s|
  s.name             = 'readalong_coreml'
  s.version          = '0.1.0'
  s.summary          = 'OpenScroll read-along: Core ML acoustic model and 16 kHz microphone.'
  s.homepage         = 'https://example.invalid'
  s.license          = { :type => 'Proprietary' }
  s.author           = 'OpenScroll'
  s.source           = { :path => '.' }
  s.source_files     = 'readalong_coreml/Sources/readalong_coreml/**/*.swift'
  s.ios.dependency 'Flutter'
  s.osx.dependency 'FlutterMacOS'
  s.ios.deployment_target = '15.0'
  s.osx.deployment_target = '12.0'
  s.swift_version = '5.0'
end
