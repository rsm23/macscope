require 'xcodeproj'
require 'fileutils'

name, bundle_id, team, version, build = ARGV
project = Xcodeproj::Project.open(Dir['*.xcodeproj'].fetch(0))
host = project.targets.find { |t| t.product_type == 'com.apple.product-type.application' }
abort 'Expected a MacScope app target' unless host
widget = project.targets.find { |t| t.name == name } || project.new_target(:app_extension, name, :ios, '16.4')
group = project.main_group.find_subpath(name, true)
group.set_source_tree('<group>')
group.set_path(name)
FileUtils.mkdir_p(name)
Dir[File.join(__dir__, '*.{swift,m,plist}')].each do |source|
  file = File.basename(source)
  FileUtils.cp(source, name)
  next if file.end_with?('.plist')
  ref = group.files.find { |f| f.path == file } || group.new_file(file)
  targets = case file
            when 'SessionAttributes.swift' then [host, widget]
            when 'SessionWidget.swift' then [widget]
            else [host]
            end
  targets.each { |target| target.source_build_phase.add_file_reference(ref, true) }
end

widget.build_configurations.each do |configuration|
  configuration.build_settings.merge!(
    'PRODUCT_BUNDLE_IDENTIFIER' => bundle_id, 'PRODUCT_NAME' => '$(TARGET_NAME)',
    'DEVELOPMENT_TEAM' => team, 'SWIFT_VERSION' => '5.0', 'SKIP_INSTALL' => 'YES',
    'APPLICATION_EXTENSION_API_ONLY' => 'YES', 'TARGETED_DEVICE_FAMILY' => '1,2',
    'INFOPLIST_FILE' => "#{name}/Info.plist", 'MARKETING_VERSION' => version,
    'CURRENT_PROJECT_VERSION' => build,
    'LD_RUNPATH_SEARCH_PATHS' => '$(inherited) @executable_path/Frameworks @executable_path/../../Frameworks'
  )
end
host.add_dependency(widget) unless host.dependencies.any? { |d| d.target == widget }
embed = host.copy_files_build_phases.find { |p| p.name == 'Embed App Extensions' } ||
        host.new_copy_files_build_phase('Embed App Extensions')
embed.dst_subfolder_spec = '13'
entry = embed.files.find { |f| f.file_ref == widget.product_reference } ||
        embed.add_file_reference(widget.product_reference)
entry.settings = { 'ATTRIBUTES' => ['RemoveHeadersOnCopy'] }
project.save
