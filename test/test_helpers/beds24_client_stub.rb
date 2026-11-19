# Remplace Beds24::Client.new le temps d'un bloc (Minitest 6 n'embarque plus minitest/mock).
class Beds24::Client
  def self.stub_new(instance)
    singleton_class.alias_method(:original_new, :new)
    define_singleton_method(:new) { |*| instance }
    yield
  ensure
    singleton_class.alias_method(:new, :original_new)
    singleton_class.remove_method(:original_new)
  end
end
