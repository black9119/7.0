Pod::Spec.new do |s|
  s.name             = 'rb_voice'
  s.version          = '1.0.0'
  s.summary          = 'Audio I/O + logging + call events for ios_voice_controller (7.0, no voice changer)'
  s.description      = '7.0：变声引擎整体剥离，仅保留 VPIO 音频 I/O、日志、来电事件；变声符号由 rb_vc_stub.c 空实现'
  s.homepage         = 'https://github.com/black9119/ios_voice_controller'
  s.license          = { :type => 'MIT' }
  s.author           = { 'black9119' => 'dev@local' }
  s.source           = { :path => '.' }
  s.source_files     = 'Classes/**/*.{h,m,c,mm}'
  # 7.0：变声实现（MeanVC2 + 局域网变声旁路）不再参与编译，由 rb_vc_stub.c 提供空符号
  s.exclude_files    = 'Classes/RbMeanvc2.mm', 'Classes/rb_sidecar.c'
  s.public_header_files = 'Classes/**/*.h'
  s.ios.deployment_target = '12.0'
  s.dependency 'Flutter'
  # 7.0：不再打包 ONNX Runtime（变声专用），包体与启动都省下来
  s.frameworks       = 'AVFoundation', 'AudioToolbox', 'CoreAudio', 'Accelerate', 'CoreFoundation', 'CoreGraphics'
  s.libraries        = 'c++'
  s.requires_arc     = true
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'CLANG_CXX_LANGUAGE_STANDARD' => 'c++17' }
end