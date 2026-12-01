import { describe, it, expect } from '@ohos/hypium';
import { BusinessError } from '@kit.BasicServicesKit';
import { FormRegistry } from '../main/ets/data/FormRegistry';

/** 模拟旧系统消息形态的真实 Error（${error} 字符串化含 message，与生产捕获对象一致） */
class LegacyCompatError extends Error implements BusinessError {
  code: number = 0;

  constructor(code: number, message: string) {
    super(message);
    this.code = code;
  }
}

export default function formRegistryTest() {
  describe('FormRegistry', () => {
    it('is_form_not_exist_error_code_16501001', 0, () => {
      const err: BusinessError = new LegacyCompatError(16501001, 'the form does not exist');
      expect(FormRegistry.isFormNotExistError(err)).assertTrue();
    });

    it('is_form_not_exist_error_other_code', 0, () => {
      const err: BusinessError = new LegacyCompatError(1, 'internal error');
      expect(FormRegistry.isFormNotExistError(err)).assertFalse();
    });

    it('is_form_not_exist_error_legacy_message_fallback', 0, () => {
      // 错误码不匹配但消息含 'does not exist'：兜底兼容旧系统消息（L8）
      const err: BusinessError = new LegacyCompatError(2, 'the form does not exist');
      expect(FormRegistry.isFormNotExistError(err)).assertTrue();
    });
  });
}
